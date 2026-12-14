import Foundation

public actor DemoChatService: ChatService {
    public let profile: AccountProfile

    private var conversations: [ChatID: Conversation]
    private var conversationOrder: [ChatID]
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
    private var isSendCurrentlySuspended: Bool = false

    private var shouldSuspendNextLoad: Bool = false
    private var loadResumeContinuation: CheckedContinuation<Void, Never>?
    private var loadSuspendedWaiters: [CheckedContinuation<Void, Never>] = []
    private var isLoadCurrentlySuspended: Bool = false

    public private(set) var listConversationsCallCount: Int = 0

    public init(seed: AccountSeed) {
        self.profile = seed.profile
        var map: [ChatID: Conversation] = [:]
        var order: [ChatID] = []
        for conversation in seed.conversations {
            map[conversation.chatID] = conversation
            order.append(conversation.chatID)
        }
        self.conversations = map
        self.conversationOrder = order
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
            isLoadCurrentlySuspended = true
            let waiters = loadSuspendedWaiters
            loadSuspendedWaiters.removeAll()
            waiters.forEach { $0.resume() }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                loadResumeContinuation = continuation
            }
            isLoadCurrentlySuspended = false
        }
        try Task.checkCancellation()
        if isUnavailable {
            throw ChatServiceError.unavailable(unavailableReason)
        }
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
        try Task.checkCancellation()
        if isUnavailable {
            throw ChatServiceError.unavailable(unavailableReason)
        }
        guard conversations[destination.chatID] != nil else {
            throw ChatServiceError.conversationNotFound(destination.chatID)
        }
        let all = messagesByChat[destination.chatID] ?? []
        let candidateSlice: ArraySlice<ChatMessage>
        if let messageID, let cutoffIndex = all.firstIndex(where: { $0.messageID == messageID }) {
            candidateSlice = all[..<cutoffIndex]
        } else {
            candidateSlice = all[...]
        }
        let slice = candidateSlice.count > limit ? Array(candidateSlice.suffix(limit)) : Array(candidateSlice)
        return MessagePage(
            conversationKey: destination.conversationKey,
            messages: slice,
            hasMore: candidateSlice.count > limit
        )
    }

    public func fetchThread(for destination: Destination, rootMessageID: MessageID) async throws -> [ChatMessage] {
        try Task.checkCancellation()
        if isUnavailable {
            throw ChatServiceError.unavailable(unavailableReason)
        }
        guard conversations[destination.chatID] != nil else {
            throw ChatServiceError.conversationNotFound(destination.chatID)
        }
        let all = messagesByChat[destination.chatID] ?? []
        return all.filter { $0.messageID == rootMessageID || $0.parentMessageID == rootMessageID }
    }

    public func sendReply(_ command: SendReplyCommand) async throws -> ChatMessage {
        if shouldSuspendNextSend {
            shouldSuspendNextSend = false
            isSendCurrentlySuspended = true
            let waiters = sendSuspendedWaiters
            sendSuspendedWaiters.removeAll()
            waiters.forEach { $0.resume() }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                sendResumeContinuation = continuation
            }
            isSendCurrentlySuspended = false
        }
        try Task.checkCancellation()
        if isUnavailable {
            throw ChatServiceError.unavailable(unavailableReason)
        }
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
        try Task.checkCancellation()
        if isUnavailable {
            throw ChatServiceError.unavailable(unavailableReason)
        }
        if let reason = failNextReactionReason {
            failNextReactionReason = nil
            throw ChatServiceError.sendFailed(reason)
        }
        guard var list = messagesByChat[command.destination.chatID],
              let index = list.firstIndex(where: { $0.messageID == command.messageID })
        else {
            throw ChatServiceError.messageNotFound(command.messageID)
        }

        var message = list[index]
        if let reactionIndex = message.reactions.firstIndex(where: { $0.emoji == command.emoji }) {
            if message.reactions[reactionIndex].contains(userID: command.reactor.userID) {
                message.reactions[reactionIndex].reactors.removeAll { $0.userID == command.reactor.userID }
                if message.reactions[reactionIndex].reactors.isEmpty {
                    message.reactions.remove(at: reactionIndex)
                }
            } else {
                message.reactions[reactionIndex].reactors.append(command.reactor)
            }
        } else {
            message.reactions.append(MessageReaction(emoji: command.emoji, reactors: [command.reactor]))
        }
        list[index] = message
        messagesByChat[command.destination.chatID] = list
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
        if isSendCurrentlySuspended { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sendSuspendedWaiters.append(continuation)
        }
    }

    public func resumeSuspendedSend() {
        if let continuation = sendResumeContinuation {
            sendResumeContinuation = nil
            continuation.resume()
        }
    }

    public func suspendNextLoad() {
        shouldSuspendNextLoad = true
    }

    public func waitUntilLoadSuspended() async {
        if isLoadCurrentlySuspended { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            loadSuspendedWaiters.append(continuation)
        }
    }

    public func resumeSuspendedLoad() {
        if let continuation = loadResumeContinuation {
            loadResumeContinuation = nil
            continuation.resume()
        }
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
        if var conversation = conversations[chatID] {
            conversation.lastActivityAt = timestamp
            conversations[chatID] = conversation
        }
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
        if var list = messagesByChat[chatID],
           let index = list.firstIndex(where: { $0.messageID == messageID })
        {
            var message = list[index]
            if isAdded {
                if let rIdx = message.reactions.firstIndex(where: { $0.emoji == emoji }) {
                    if !message.reactions[rIdx].contains(userID: reactor.userID) {
                        message.reactions[rIdx].reactors.append(reactor)
                    }
                } else {
                    message.reactions.append(MessageReaction(emoji: emoji, reactors: [reactor]))
                }
            } else if let rIdx = message.reactions.firstIndex(where: { $0.emoji == emoji }) {
                message.reactions[rIdx].reactors.removeAll { $0.userID == reactor.userID }
                if message.reactions[rIdx].reactors.isEmpty {
                    message.reactions.remove(at: rIdx)
                }
            }
            list[index] = message
            messagesByChat[chatID] = list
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
            parentMessageID: nil,
            timestamp: Date(),
            eventID: eventID,
            sessionGeneration: sessionGeneration
        )
    }

    // MARK: - Private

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
