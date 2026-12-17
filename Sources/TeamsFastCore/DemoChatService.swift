import Foundation

private actor AsyncGate {
    private var shouldSuspend = false
    private var resumeContinuation: CheckedContinuation<Void, Never>?
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func arm() { shouldSuspend = true }

    func pauseIfArmed() async {
        guard shouldSuspend else { return }
        shouldSuspend = false
        waiters.forEach { $0.resume() }
        waiters.removeAll()
        await withCheckedContinuation { resumeContinuation = $0 }
    }

    func waitUntilSuspended() async {
        guard resumeContinuation == nil else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func resume() {
        resumeContinuation?.resume()
        resumeContinuation = nil
    }
}

public actor DemoChatService: ChatService {
    public let profile: AccountProfile
    let presence: [UserID: UserPresence]
    public nonisolated var supportsCalendar: Bool { true }
    public nonisolated var supportsMail: Bool { true }

    private var conversations: [ChatID: Conversation]
    private let conversationOrder: [ChatID]
    private var messagesByChat: [ChatID: [ChatMessage]]
    private var calendarEvents: [CalendarEvent]
    private var mailFolders: [MailFolder]
    private var mailMessages: [MailMessage]

    private var isUnavailable = false
    private var unavailableReason = "Workspace temporarily unavailable"
    private var failNextSendReason: String?
    private var failNextReactionReason: String?
    private var failNextCalendarReason: String?
    private var failNextMailReason: String?
    private var nextMessageCounter = 1
    private var nextEventCounter = 1
    private var nextMailCounter = 1
    private var nextSyntheticIncomingCounter = 1
    private var streamContinuations: [UUID: AsyncStream<ChatEvent>.Continuation] = [:]

    private let sendGate = AsyncGate()
    private let loadGate = AsyncGate()

    public private(set) var listConversationsCallCount = 0

    public init(seed: AccountSeed) {
        self.profile = seed.profile
        self.presence = seed.presence
        self.conversations = Dictionary(seed.conversations.map { ($0.chatID, $0) }, uniquingKeysWith: { _, last in last })
        self.conversationOrder = seed.conversations.map(\.chatID)
        self.messagesByChat = seed.messagesByChat
        self.calendarEvents = seed.calendarEvents
        self.mailFolders = seed.mailFolders
        self.mailMessages = seed.mailMessages
    }

    // MARK: - Chat

    public func listConversations(
        accountID: AccountID,
        sessionGeneration: SessionGeneration
    ) async throws -> [Conversation] {
        listConversationsCallCount += 1
        await loadGate.pauseIfArmed()
        try checkAvailability()
        return conversationOrder.compactMap { conversations[$0] }
    }

    public func fetchMessages(
        for destination: Destination,
        limit: Int,
        before messageID: MessageID?
    ) async throws -> MessagePage {
        try checkAvailability()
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

    public func mentionCandidates(for destination: Destination) throws -> [Mention] {
        guard destination.accountID == profile.id, let chat = conversations[destination.chatID] else { return [] }
        return chat.participants.filter { $0 != profile.userDisplayName }.map {
            Mention(userID: UserID("demo-" + $0), displayName: $0)
        }
    }

    public func sendReply(_ command: SendReplyCommand) async throws -> ChatMessage {
        await sendGate.pauseIfArmed()
        try checkAvailability()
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
            key: MessageKey(accountID: profile.id, chatID: command.destination.chatID, messageID: messageID),
            senderName: profile.userDisplayName,
            isFromCurrentUser: true,
            body: command.body,
            timestamp: now,
            parentMessageID: command.destination.threadRootMessageID,
            senderID: profile.userID, mentions: command.mentions
        )
        messagesByChat[command.destination.chatID, default: []].append(message)
        conversation.lastActivityAt = now
        conversations[command.destination.chatID] = conversation
        return message
    }

    public func toggleReaction(_ command: ToggleReactionCommand) async throws -> ChatMessage {
        let chatID = command.destination.chatID
        let key = try command.validatedKey(for: profile)
        await sendGate.pauseIfArmed()
        try Task.checkCancellation()
        try checkAvailability()
        if let reason = failNextReactionReason {
            failNextReactionReason = nil
            throw ChatServiceError.sendFailed(reason)
        }
        guard let index = messagesByChat[chatID]?.firstIndex(where: { $0.key == key }),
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
            Task { await self.registerStream(id: streamID, continuation: continuation) }
            continuation.onTermination = { @Sendable _ in
                Task { await self.unregisterStream(id: streamID) }
            }
        }
    }

    // MARK: - Calendar

    public func listCalendarEvents(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        from: Date,
        to: Date
    ) async throws -> [CalendarEvent] {
        try checkAvailability()
        return calendarEvents
            .filter { $0.end >= from && $0.start <= to }
            .sorted { ($0.start, $0.eventID.rawValue) < ($1.start, $1.eventID.rawValue) }
    }

    public func respondToCalendarEvent(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        eventID: CalendarEventID,
        response: CalendarResponseStatus
    ) async throws {
        try checkAvailability()
        if let reason = failNextCalendarReason {
            failNextCalendarReason = nil
            throw ChatServiceError.sendFailed(reason)
        }
        guard let index = calendarEvents.firstIndex(where: { $0.eventID == eventID }) else {
            throw ChatServiceError.eventNotFound(eventID)
        }
        calendarEvents[index].responseStatus = response
    }

    public func createCalendarEvent(_ request: CreateCalendarEventRequest) async throws -> CalendarEvent {
        try checkAvailability()
        if let reason = failNextCalendarReason {
            failNextCalendarReason = nil
            throw ChatServiceError.sendFailed(reason)
        }
        let id = CalendarEventID("local-evt-\(nextEventCounter)")
        nextEventCounter += 1
        let attendees = request.attendeeEmails.map { CalendarAttendee(name: $0, email: $0, status: .none) }
        let meetingURL = request.isOnlineMeeting
            ? URL(string: "https://teams.microsoft.com/l/meetup-join/demo-\(id.rawValue)")
            : nil
        let event = CalendarEvent(
            key: CalendarEventKey(accountID: profile.id, eventID: id),
            subject: request.subject,
            start: request.start,
            end: request.end,
            isAllDay: request.isAllDay,
            location: request.location?.isEmpty == false ? request.location : (request.isOnlineMeeting ? "Microsoft Teams Meeting" : nil),
            organizerName: profile.userDisplayName,
            attendees: attendees,
            bodyPreview: request.notes,
            onlineMeetingURL: meetingURL,
            responseStatus: .organizer
        )
        calendarEvents.append(event)
        calendarEvents.sort { ($0.start, $0.eventID.rawValue) < ($1.start, $1.eventID.rawValue) }
        return event
    }

    public func deleteCalendarEvent(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        eventID: CalendarEventID
    ) async throws {
        try checkAvailability()
        if let reason = failNextCalendarReason {
            failNextCalendarReason = nil
            throw ChatServiceError.sendFailed(reason)
        }
        guard let index = calendarEvents.firstIndex(where: { $0.eventID == eventID }) else {
            throw ChatServiceError.eventNotFound(eventID)
        }
        calendarEvents.remove(at: index)
    }

    // MARK: - Mail

    public func listMailFolders(
        accountID: AccountID,
        sessionGeneration: SessionGeneration
    ) async throws -> [MailFolder] {
        try checkAvailability()
        return mailFolders.map { folder in
            let inFolder = mailMessages.filter { $0.folderID == folder.id }
            var updated = folder
            updated.totalCount = inFolder.count
            updated.unreadCount = inFolder.filter { !$0.isRead }.count
            return updated
        }
    }

    public func listMailMessages(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        folderID: MailFolderID,
        nextPage: URL?
    ) async throws -> MailPage {
        try checkAvailability()
        let messages = mailMessages.filter { $0.folderID == folderID }.sorted { $0.receivedAt > $1.receivedAt }
        return MailPage(messages: messages)
    }

    public func setMailRead(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        messageID: MailMessageID,
        isRead: Bool
    ) async throws -> MailMessage {
        try checkAvailability()
        if let reason = failNextMailReason {
            failNextMailReason = nil
            throw ChatServiceError.sendFailed(reason)
        }
        guard let index = mailMessages.firstIndex(where: { $0.messageID == messageID }) else {
            throw ChatServiceError.mailNotFound(messageID)
        }
        mailMessages[index].isRead = isRead
        return mailMessages[index]
    }

    public func setMailFlagged(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        messageID: MailMessageID,
        isFlagged: Bool
    ) async throws -> MailMessage {
        try checkAvailability()
        if let reason = failNextMailReason {
            failNextMailReason = nil
            throw ChatServiceError.sendFailed(reason)
        }
        guard let index = mailMessages.firstIndex(where: { $0.messageID == messageID }) else {
            throw ChatServiceError.mailNotFound(messageID)
        }
        mailMessages[index].isFlagged = isFlagged
        return mailMessages[index]
    }

    public func moveMailMessage(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        messageID: MailMessageID,
        toFolderID: MailFolderID
    ) async throws -> MailMessage {
        try checkAvailability()
        if let reason = failNextMailReason {
            failNextMailReason = nil
            throw ChatServiceError.sendFailed(reason)
        }
        guard let index = mailMessages.firstIndex(where: { $0.messageID == messageID }) else {
            throw ChatServiceError.mailNotFound(messageID)
        }
        mailMessages[index].folderID = toFolderID
        return mailMessages[index]
    }

    public func deleteMailMessage(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        messageID: MailMessageID
    ) async throws {
        try checkAvailability()
        if let reason = failNextMailReason {
            failNextMailReason = nil
            throw ChatServiceError.sendFailed(reason)
        }
        guard let index = mailMessages.firstIndex(where: { $0.messageID == messageID }) else {
            throw ChatServiceError.mailNotFound(messageID)
        }
        mailMessages.remove(at: index)
    }

    public func sendMail(_ command: SendMailCommand) async throws -> MailMessage {
        try checkAvailability()
        if let reason = failNextMailReason {
            failNextMailReason = nil
            throw ChatServiceError.sendFailed(reason)
        }
        let id = MailMessageID("local-mail-\(nextMailCounter)")
        nextMailCounter += 1
        let domain = profile.displayName.lowercased() + ".example"
        let sender = MailAddress(
            name: profile.userDisplayName,
            address: "\(profile.userDisplayName.split(separator: " ").first?.lowercased() ?? "user")@\(domain)"
        )
        let preview = command.body.trimmingCharacters(in: .whitespacesAndNewlines)
        let sent = MailMessage(
            key: MailMessageKey(accountID: profile.id, messageID: id),
            folderID: .sent,
            subject: command.subject,
            from: sender,
            to: command.to.map { MailAddress(name: $0, address: $0) },
            cc: command.cc.map { MailAddress(name: $0, address: $0) },
            receivedAt: Date(),
            bodyPreview: String(preview.prefix(120)),
            bodyText: command.body,
            isRead: true
        )
        mailMessages.insert(sent, at: 0)
        return sent
    }

    // MARK: - Test controls

    public func setUnavailable(
        _ unavailable: Bool,
        reason: String = "Workspace temporarily unavailable",
        sessionGeneration: SessionGeneration
    ) {
        self.isUnavailable = unavailable
        self.unavailableReason = reason
        let state: WorkspaceConnectionState = unavailable ? .unavailable(reason) : .connected
        broadcast(ChatEvent(
            eventID: EventID("conn-\(UUID().uuidString)"),
            accountID: profile.id,
            sessionGeneration: sessionGeneration,
            payload: .connectionChanged(state)
        ))
    }

    public func currentUnavailableState() -> Bool { isUnavailable }
    public func setFailNextSendOnce(reason: String? = "Simulated delivery failure") { failNextSendReason = reason }
    public func setFailNextReactionOnce(reason: String? = "Simulated reaction failure") { failNextReactionReason = reason }
    public func setFailNextCalendarMutationOnce(reason: String? = "Simulated calendar update failure") { failNextCalendarReason = reason }
    public func setFailNextMailMutationOnce(reason: String? = "Simulated mail update failure") { failNextMailReason = reason }

    public func suspendNextSend() async { await sendGate.arm() }
    public func waitUntilSendSuspended() async { await sendGate.waitUntilSuspended() }
    public func resumeSuspendedSend() async { await sendGate.resume() }

    public func suspendNextLoad() async { await loadGate.arm() }
    public func waitUntilLoadSuspended() async { await loadGate.waitUntilSuspended() }
    public func resumeSuspendedLoad() async { await loadGate.resume() }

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

    public func emitRawEvent(_ event: ChatEvent) { broadcast(event) }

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
        let event = ChatEvent(
            eventID: eventID,
            accountID: profile.id,
            sessionGeneration: sessionGeneration,
            chatID: chatID,
            payload: .reactionUpdated(
                messageKey: MessageKey(accountID: profile.id, chatID: chatID, messageID: messageID),
                emoji: emoji,
                reactor: reactor,
                isAdded: isAdded
            )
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
            ("Nora Lindholm", "The dock schedule is ready for review."),
            ("Kenji Sato", "Build #418 passed smoke checks. Dropping the summary in this channel."),
            ("Priya Nair", "Can we confirm the release checklist before 14:00?"),
        ]
        let sample = samples[(index - 1) % samples.count]
        return injectIncomingMessage(
            chatID: chatID,
            messageID: MessageID("demo-in-\(index)"),
            senderName: sample.sender,
            body: "[\(profile.displayName)] \(sample.body) (#\(index))",
            eventID: EventID("demo-evt-\(profile.id.rawValue)-\(index)"),
            sessionGeneration: sessionGeneration
        )
    }

    private func checkAvailability() throws {
        try Task.checkCancellation()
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
