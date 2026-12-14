import Foundation

public actor DemoChatService: ChatService {
    public let profile: AccountProfile

    private var conversations: [ChatID: Conversation]
    private let conversationOrder: [ChatID]
    private var messagesByChat: [ChatID: [ChatMessage]]
    private var isUnavailable: Bool = false
    private var unavailableReason: String = "Workspace temporarily unavailable"
    private var failNextSendReason: String?
    private var failNextReactionReason: String?
    private var nextMessageCounter: Int = 1
    private var nextSyntheticIncomingCounter: Int = 1
    private var streamContinuations: [UUID: AsyncStream<ChatEvent>.Continuation] = [:]

    private var shouldSuspendNextSend: Bool = false
    private var sendResumeContinuation: CheckedContinuation<Void, Never>?
    private var sendSuspendedWaiters: [CheckedContinuation<Void, Never>] = []

    private var shouldSuspendNextLoad: Bool = false
    private var loadResumeContinuation: CheckedContinuation<Void, Never>?
    private var loadSuspendedWaiters: [CheckedContinuation<Void, Never>] = []

    public private(set) var listConversationsCallCount: Int = 0

    public init(seed: AccountSeed) {
        self.profile = seed.profile
        self.conversations = Dictionary(seed.conversations.map { ($0.chatID, $0) }, uniquingKeysWith: { _, last in last })
        self.conversationOrder = seed.conversations.map(\.chatID)
        self.messagesByChat = seed.messagesByChat
    }

    // MARK: - ChatService

    public func listConversations(
        accountID: AccountID,
        sessionGeneration: SessionGeneration
    ) async throws -> [Conversation] {
        listConversationsCallCount += 1
        if shouldSuspendNextLoad {
            shouldSuspendNextLoad = false
            loadSuspendedWaiters.forEach { $0.resume() }
            loadSuspendedWaiters.removeAll()
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                loadResumeContinuation = continuation
            }
        }
        try checkAvailability(for: accountID)
        return conversationOrder.compactMap { conversations[$0] }
    }

    public func fetchMessages(for destination: Destination, limit: Int) async throws -> MessagePage {
        try await fetchMessages(for: destination, limit: limit, before: nil)
    }

    public func fetchMessages(
        for destination: Destination,
        limit: Int,
        before messageID: MessageID?
    ) async throws -> MessagePage {
        try checkAvailability(for: destination.accountID)
        guard conversations[destination.chatID] != nil else {
            throw ChatServiceError.conversationNotFound(destination.chatID)
        }
        let all = messagesByChat[destination.chatID] ?? []
        let end = messageID.flatMap { id in all.firstIndex { $0.messageID == id } } ?? all.endIndex
        let candidates = all[..<end]
        return MessagePage(
            conversationKey: destination.conversationKey,
            messages: Array(candidates.suffix(limit)),
            hasMore: candidates.count > limit
        )
    }

    public func fetchThread(for destination: Destination, rootMessageID: MessageID) async throws -> [ChatMessage] {
        try checkAvailability(for: destination.accountID)
        guard conversations[destination.chatID] != nil else {
            throw ChatServiceError.conversationNotFound(destination.chatID)
        }
        let all = messagesByChat[destination.chatID] ?? []
        return all.filter { $0.messageID == rootMessageID || $0.parentMessageID == rootMessageID }
    }

    public func sendReply(_ command: SendReplyCommand) async throws -> ChatMessage {
        if shouldSuspendNextSend {
            shouldSuspendNextSend = false
            sendSuspendedWaiters.forEach { $0.resume() }
            sendSuspendedWaiters.removeAll()
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                sendResumeContinuation = continuation
            }
        }
        try checkAvailability(for: command.destination.accountID)
        if let reason = failNextSendReason {
            failNextSendReason = nil
            throw ChatServiceError.sendFailed(reason)
        }
        guard var conversation = conversations[command.destination.chatID] else {
            throw ChatServiceError.conversationNotFound(command.destination.chatID)
        }

        let messageID = MessageID("local-\(nextMessageCounter)")
        nextMessageCounter += 1
        let now = Date()
        let message = ChatMessage(
            key: MessageKey(
                accountID: profile.id,
                chatID: command.destination.chatID,
                messageID: messageID
            ),
            senderName: profile.userDisplayName,
            isFromCurrentUser: true,
            body: command.body,
            timestamp: now,
            parentMessageID: command.destination.threadRootMessageID
        )
        messagesByChat[command.destination.chatID, default: []].append(message)
        conversation.lastActivityAt = now
        conversations[command.destination.chatID] = conversation
        return message
    }

    public func toggleReaction(_ command: ToggleReactionCommand) async throws -> ChatMessage {
        try checkAvailability(for: command.destination.accountID)
        if let reason = failNextReactionReason {
            failNextReactionReason = nil
            throw ChatServiceError.sendFailed(reason)
        }
        let chatID = command.destination.chatID
        guard let index = messagesByChat[chatID]?.firstIndex(where: { $0.messageID == command.messageID }),
              var message = messagesByChat[chatID]?[index]
        else {
            throw ChatServiceError.messageNotFound(command.messageID)
        }

        let isAdded = !message.hasReaction(command.emoji, from: command.reactor.userID)
        message.setReaction(command.emoji, from: command.reactor, isAdded: isAdded)
        messagesByChat[chatID]?[index] = message
        return message
    }

    public nonisolated func events(
        accountID: AccountID,
        sessionGeneration: SessionGeneration
    ) -> AsyncStream<ChatEvent> {
        let streamID = UUID()
        return AsyncStream { continuation in
            Task {
                await self.registerStream(id: streamID, continuation: continuation)
            }
            continuation.onTermination = { @Sendable _ in
                Task {
                    await self.unregisterStream(id: streamID)
                }
            }
        }
    }

    // MARK: - Deterministic Demo & Test Controls

    public func setUnavailable(
        _ unavailable: Bool,
        reason: String = "Workspace temporarily unavailable",
        sessionGeneration: SessionGeneration
    ) {
        self.isUnavailable = unavailable
        self.unavailableReason = reason
        let state: WorkspaceConnectionState = unavailable ? .unavailable(reason) : .connected
        let event = ChatEvent(
            eventID: EventID("conn-\(UUID().uuidString)"),
            accountID: profile.id,
            sessionGeneration: sessionGeneration,
            chatID: nil,
            payload: .connectionChanged(state)
        )
        broadcast(event)
    }

    public func currentUnavailableState() -> Bool {
        isUnavailable
    }

    public func setFailNextSendOnce(reason: String? = "Simulated delivery failure") {
        failNextSendReason = reason
    }

    public func setFailNextReactionOnce(reason: String? = "Simulated reaction failure") {
        failNextReactionReason = reason
    }

    public func suspendNextSend() {
        shouldSuspendNextSend = true
    }

    public func waitUntilSendSuspended() async {
        if sendResumeContinuation != nil { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sendSuspendedWaiters.append(continuation)
        }
    }

    public func resumeSuspendedSend() {
        sendResumeContinuation?.resume()
        sendResumeContinuation = nil
    }

    public func suspendNextLoad() {
        shouldSuspendNextLoad = true
    }

    public func waitUntilLoadSuspended() async {
        if loadResumeContinuation != nil { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            loadSuspendedWaiters.append(continuation)
        }
    }

    public func resumeSuspendedLoad() {
        loadResumeContinuation?.resume()
        loadResumeContinuation = nil
    }

    @discardableResult
    public func injectIncomingMessage(
        chatID: ChatID,
        messageID: MessageID,
        senderName: String,
        body: String,
        parentMessageID: MessageID? = nil,
        timestamp: Date = Date(),
        eventID: EventID,
        sessionGeneration: SessionGeneration
    ) -> ChatEvent {
        let message = ChatMessage(
            key: MessageKey(accountID: profile.id, chatID: chatID, messageID: messageID),
            senderName: senderName,
            isFromCurrentUser: false,
            body: body,
            timestamp: timestamp,
            parentMessageID: parentMessageID
        )
        if !(messagesByChat[chatID]?.contains(where: { $0.messageID == messageID }) ?? false) {
            messagesByChat[chatID, default: []].append(message)
        }
        conversations[chatID]?.lastActivityAt = timestamp
        let event = ChatEvent(
            eventID: eventID,
            accountID: profile.id,
            sessionGeneration: sessionGeneration,
            chatID: chatID,
            payload: .messageReceived(message)
        )
        broadcast(event)
        return event
    }

    public func emitRawEvent(_ event: ChatEvent) {
        broadcast(event)
    }

    @discardableResult
    public func injectIncomingReaction(
        chatID: ChatID,
        messageID: MessageID,
        emoji: String,
        reactor: ReactionReactor,
        isAdded: Bool = true,
        eventID: EventID,
        sessionGeneration: SessionGeneration
    ) -> ChatEvent {
        if let index = messagesByChat[chatID]?.firstIndex(where: { $0.messageID == messageID }) {
            messagesByChat[chatID]?[index].setReaction(emoji, from: reactor, isAdded: isAdded)
        }
        let messageKey = MessageKey(accountID: profile.id, chatID: chatID, messageID: messageID)
        let event = ChatEvent(
            eventID: eventID,
            accountID: profile.id,
            sessionGeneration: sessionGeneration,
            chatID: chatID,
            payload: .reactionUpdated(messageKey: messageKey, emoji: emoji, reactor: reactor, isAdded: isAdded)
        )
        broadcast(event)
        return event
    }

    @discardableResult
    public func emitSyntheticIncomingMessage(
        chatID: ChatID = ChatID("general"),
        sessionGeneration: SessionGeneration
    ) -> ChatEvent {
        let index = nextSyntheticIncomingCounter
        nextSyntheticIncomingCounter += 1
        let samples: [(sender: String, body: String)] = [
            ("Nora Lindholm", "Updated the offline handoff notes in #general — ready for a quick review."),
            ("Kenji Sato", "Build #418 passed smoke checks. Dropping the summary in this channel."),
            ("Priya Nair", "Can we confirm the release checklist before 14:00?"),
        ]
        let sample = samples[(index - 1) % samples.count]
        let body = "[\(profile.displayName)] \(sample.body) (#\(index))"
        let messageID = MessageID("demo-in-\(index)")
        let eventID = EventID("demo-evt-\(profile.id.rawValue)-\(index)")
        return injectIncomingMessage(
            chatID: chatID,
            messageID: messageID,
            senderName: sample.sender,
            body: body,
            eventID: eventID,
            sessionGeneration: sessionGeneration
        )
    }

    // MARK: - Private

    private func checkAvailability(for accountID: AccountID) throws {
        try Task.checkCancellation()
        guard accountID == profile.id else {
            throw ChatServiceError.unavailable("Account mismatch for demo service.")
        }
        if isUnavailable { throw ChatServiceError.unavailable(unavailableReason) }
    }

    private func registerStream(id: UUID, continuation: AsyncStream<ChatEvent>.Continuation) {
        streamContinuations[id] = continuation
    }

    private func unregisterStream(id: UUID) {
        streamContinuations.removeValue(forKey: id)
    }

    private func broadcast(_ event: ChatEvent) {
        for continuation in streamContinuations.values {
            continuation.yield(event)
        }
    }
}
