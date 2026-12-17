import Foundation
import Observation

@MainActor
@Observable
public final class AccountWorkspace: Identifiable {
    public let profile: AccountProfile
    public nonisolated var id: AccountID { profile.id }
    public nonisolated var accountID: AccountID { profile.id }

    public private(set) var sessionGeneration: SessionGeneration
    public private(set) var connectionState: WorkspaceConnectionState = .connected
    public private(set) var conversations: [Conversation] = []
    public private(set) var messagesByChat: [ChatID: [ChatMessage]] = [:]
    public var selectedChatID: ChatID?
    public var selectedThreadRootIDByChat: [ChatID: MessageID] {
        draftsByChat.compactMapValues(\.replyingToMessageID)
    }
    public var activeSection: WorkspaceSection = .chat
    public var draftsByChat: [ChatID: DraftState] = [:]
    public var scrollAnchorsByChat: [ChatID: ScrollAnchor] = [:]
    public private(set) var unseenBelowCountByChat: [ChatID: Int] = [:]
    public private(set) var hasMoreMessagesByChat: [ChatID: Bool] = [:]
    public private(set) var isLoadingOlderByChat: [ChatID: Bool] = [:]
    public private(set) var pendingSends: [PendingSend] = []
    public internal(set) var lastErrorMessage: String?
    public private(set) var isLoaded: Bool = false
    public private(set) var isSignedOut: Bool = false
    public private(set) var timelineRevision: UInt64 = 0

    public private(set) var channelErrorMessage: String?
    public private(set) var isLoadingChannels = false
    public private(set) var needsChannelRefresh = false
    public private(set) var isRefreshing = false
    public internal(set) var mailErrorMessage: String?
    public internal(set) var calendarErrorMessage: String?

    // Calendar state
    public internal(set) var calendarEvents: [CalendarEvent] = []
    public var selectedCalendarEventID: CalendarEventID?
    public var calendarViewMode: CalendarViewMode = .week
    public var calendarFocusDate: Date = DemoFixtures.baseDate
    public internal(set) var isLoadingCalendar: Bool = false
    public internal(set) var calendarLoaded: Bool = false

    // Mail state
    public internal(set) var mailFolders: [MailFolder] = []
    public var selectedMailFolderID: MailFolderID = .inbox
    public internal(set) var mailByFolder: [MailFolderID: [MailMessage]] = [:]
    public var selectedMailID: MailMessageID?
    public var mailFilter: MailFilter = .all
    public var mailSearchQuery: String = ""
    public internal(set) var isLoadingMail: Bool = false
    public internal(set) var mailLoaded: Bool = false

    @ObservationIgnored let service: any ChatService
    @ObservationIgnored private let cacheStore: (any AccountCacheStore)?
    @ObservationIgnored private let isConversationFocused: @MainActor (ConversationKey) -> Bool
    @ObservationIgnored private let onAlert: @MainActor (InAppAlert) -> Void

    @ObservationIgnored private var conversationIndexByChatID: [ChatID: Int] = [:]
    @ObservationIgnored private var timelineCacheByChat: [ChatID: TimelineSnapshot] = [:]
    @ObservationIgnored private var seenEventIDsByChat: [ChatID: Set<EventID>] = [:]
    @ObservationIgnored private var seenMessageIDsByChat: [ChatID: Set<MessageID>] = [:]
    @ObservationIgnored private var pendingReactions: Set<MessageKey> = []
    @ObservationIgnored private var eventStreamTask: Task<Void, Never>?
    @ObservationIgnored var activeTasks: [UUID: Task<Bool, Never>] = [:]

    public init(
        profile: AccountProfile,
        sessionGeneration: SessionGeneration,
        service: any ChatService,
        cacheStore: (any AccountCacheStore)? = nil,
        isConversationFocused: @escaping @MainActor (ConversationKey) -> Bool,
        onAlert: @escaping @MainActor (InAppAlert) -> Void
    ) {
        self.profile = profile
        self.sessionGeneration = sessionGeneration
        self.service = service
        self.cacheStore = cacheStore
        self.isConversationFocused = isConversationFocused
        self.onAlert = onAlert
        if !(service is DemoChatService) {
            self.calendarFocusDate = Date()
        }
    }

    // MARK: - Computed Helpers

    public var isReadOnly: Bool { service.isReadOnly }
    public var supportsCalendar: Bool { service.supportsCalendar }
    public var supportsMail: Bool { service.supportsMail }
    public var canEditCalendar: Bool { service.canEditCalendar }
    public var canEditMail: Bool { service.canEditMail }
    public var canSendMail: Bool { service.canSendMail }

    public func canSend(in chatID: ChatID) -> Bool {
        guard !isSignedOut, let chat = conversation(for: chatID) else { return false }
        return chat.kind == .channel ? service.canSendChannelMessages : !isReadOnly
    }

    var isDemoService: Bool { service is DemoChatService }

    public func hasMoreMessages(for chatID: ChatID) -> Bool {
        hasMoreMessagesByChat[chatID] ?? false
    }

    public func isLoadingOlderMessages(for chatID: ChatID) -> Bool {
        isLoadingOlderByChat[chatID] ?? false
    }

    public var totalUnreadCount: Int {
        conversations.reduce(0) { $0 + $1.unreadCount }
    }

    public var selectedConversation: Conversation? {
        guard let selectedChatID else { return nil }
        return conversation(for: selectedChatID)
    }

    public var orderedConversations: [Conversation] {
        ConversationKind.allCases.flatMap { conversations(of: $0) }
    }

    public func conversation(for chatID: ChatID) -> Conversation? {
        conversationIndexByChatID[chatID].map { conversations[$0] }
    }

    public func conversations(of kind: ConversationKind) -> [Conversation] {
        conversations.filter { $0.kind == kind }
    }

    public func messages(for chatID: ChatID) -> [ChatMessage] {
        messagesByChat[chatID] ?? []
    }

    public func threadReplies(for chatID: ChatID, rootMessageID: MessageID) -> [ChatMessage] {
        messages(for: chatID).filter { $0.parentMessageID == rootMessageID }
    }

    public func timelineSnapshot(for chatID: ChatID) -> TimelineSnapshot {
        if let cached = timelineCacheByChat[chatID] {
            return cached
        }
        let all = messages(for: chatID)
        guard !all.isEmpty else {
            timelineCacheByChat[chatID] = .empty
            return .empty
        }

        var topLevel: [ChatMessage] = []
        var repliesByRoot: [MessageID: [ChatMessage]] = [:]
        topLevel.reserveCapacity(all.count)

        let loadedIDs = seenMessageIDsByChat[chatID] ?? []
        for message in all {
            if let parentID = message.parentMessageID, parentID != message.messageID, loadedIDs.contains(parentID) {
                repliesByRoot[parentID, default: []].append(message)
            } else {
                topLevel.append(message)
            }
        }

        var rows: [TimelineRow] = []
        rows.reserveCapacity(all.count)
        var indexByID: [MessageID: Int] = [:]
        indexByID.reserveCapacity(all.count)

        for root in topLevel {
            let replies = repliesByRoot[root.messageID] ?? []
            indexByID[root.messageID] = rows.count
            rows.append(.rootMessage(
                root,
                replyCount: replies.count,
                meetingURL: MeetingHandoff.extractMeetingURL(from: root.body)
            ))
            for (offset, reply) in replies.enumerated() {
                indexByID[reply.messageID] = rows.count
                rows.append(
                    .threadReply(
                        reply,
                        rootMessageID: root.messageID,
                        isLastReply: offset == replies.count - 1,
                        meetingURL: MeetingHandoff.extractMeetingURL(from: reply.body)
                    )
                )
            }
        }

        let snapshot = TimelineSnapshot(rows: rows, rowIndexByMessageID: indexByID)
        timelineCacheByChat[chatID] = snapshot
        return snapshot
    }

    public func draft(for chatID: ChatID) -> DraftState {
        draftsByChat[chatID] ?? DraftState()
    }

    public func setDraftText(_ text: String, for chatID: ChatID) {
        guard draftsByChat[chatID]?.text != text else { return }
        draftsByChat[chatID, default: DraftState()].text = text
        persistCacheIfConfigured()
    }

    public func setReplyingTo(_ messageID: MessageID?, for chatID: ChatID) {
        draftsByChat[chatID, default: DraftState()].replyingToMessageID = messageID
        persistCacheIfConfigured()
    }

    public func setScrollAnchor(_ anchor: ScrollAnchor, for chatID: ChatID) {
        scrollAnchorsByChat[chatID] = anchor
    }

    public func updateScrollAnchor(_ anchor: ScrollAnchor, for chatID: ChatID) {
        if scrollAnchorsByChat[chatID] != anchor {
            scrollAnchorsByChat[chatID] = anchor
        }
        if anchor.isPinnedToBottom {
            if (unseenBelowCountByChat[chatID] ?? 0) != 0 {
                unseenBelowCountByChat[chatID] = 0
            }
            if selectedChatID == chatID {
                markFocusedConversationReadIfVisible()
            }
        }
    }

    public func jumpToBottom(for chatID: ChatID) {
        let anchor = ScrollAnchor(messageID: messagesByChat[chatID]?.last?.messageID)
        updateScrollAnchor(anchor, for: chatID)
    }

    public func unseenBelowCount(for chatID: ChatID) -> Int {
        unseenBelowCountByChat[chatID] ?? 0
    }

    public func pendingSends(for chatID: ChatID) -> [PendingSend] {
        pendingSends.filter { $0.destination.chatID == chatID }
    }

    public func clearError() {
        lastErrorMessage = nil
    }

    // MARK: - Unread Navigation & Local Search

    public func nextUnreadChatID(
        from current: ChatID?,
        direction: UnreadNavigationDirection
    ) -> ChatID? {
        let ordered = orderedConversations
        guard !ordered.isEmpty else { return nil }

        let count = ordered.count
        let startIndex: Int
        if let current, let idx = ordered.firstIndex(where: { $0.chatID == current }) {
            startIndex = idx
        } else {
            startIndex = direction == .next ? -1 : count
        }

        let step = direction == .next ? 1 : -1
        for offset in 1...count {
            let candidateIdx = (startIndex + offset * step + count) % count
            let candidate = ordered[candidateIdx]
            if candidate.unreadCount > 0 {
                return candidate.chatID
            }
        }
        return nil
    }

    public func markConversationRead(_ chatID: ChatID) {
        guard !isSignedOut, conversationIndexByChatID[chatID] != nil else { return }
        markRead(chatID)
        persistCacheIfConfigured()
    }

    public func searchMessages(matching query: String, limit: Int = 50) -> [MessageSearchResult] {
        guard !isSignedOut else { return [] }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }

        var matches: [MessageSearchResult] = []
        for conversation in conversations {
            for message in messages(for: conversation.chatID) {
                guard message.body.localizedCaseInsensitiveContains(trimmed) ||
                      message.senderName.localizedCaseInsensitiveContains(trimmed) else { continue }

                let destination = Destination(
                    accountID: accountID,
                    sessionGeneration: sessionGeneration,
                    chatID: conversation.chatID,
                    threadRootMessageID: message.parentMessageID,
                    targetMessageID: message.messageID
                )
                matches.append(
                    MessageSearchResult(
                        id: message.key,
                        destination: destination,
                        accountName: profile.displayName,
                        conversationTitle: conversation.title,
                        conversationKind: conversation.kind,
                        senderName: message.senderName,
                        body: message.body,
                        timestamp: message.timestamp,
                        isThreadReply: message.parentMessageID != nil
                    )
                )
            }
        }

        matches.sort(by: MessageSearchResult.newestFirst)
        return Array(matches.prefix(limit))
    }

    // MARK: - Loading & Lifecycle

    public func loadInitial() async {
        guard !isSignedOut else { return }
        let targetGeneration = sessionGeneration

        hydrateFromCacheIfAvailable(expectedGeneration: targetGeneration)
        await loadWorkspace(initial: true)
    }

    private func loadWorkspace(initial: Bool) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let generation = sessionGeneration
        // A denied optional Graph permission must not disconnect chat, or vice versa.
        async let calendar: Void = loadCalendar(around: calendarFocusDate)
        async let mail: Void = loadMail()
        await reconnect()
        guard !isSignedOut, sessionGeneration == generation else { return }
        async let channels: Void = loadChannels(generation: generation)

        if initial && isDemoService && connectionState.isConnected {
            for conversation in conversations {
                guard !isSignedOut else { return }
                await fetchMessages(for: Destination(
                    accountID: accountID, sessionGeneration: generation, chatID: conversation.chatID
                ))
            }
        } else if let chatID = selectedConversation?.chatID, connectionState.isConnected {
            await fetchMessages(for: Destination(accountID: accountID, sessionGeneration: generation, chatID: chatID))
        }
        _ = await (calendar, mail, channels)
        persistCacheIfConfigured()
    }

    private func loadChannels(generation: SessionGeneration) async {
        guard !isSignedOut, service.supportsChannels else { return }
        needsChannelRefresh = false
        isLoadingChannels = true
        defer { isLoadingChannels = false }
        do {
            let channels = try await service.listChannels(accountID: accountID, sessionGeneration: generation)
            guard !isSignedOut, sessionGeneration == generation else { return }
            channelErrorMessage = nil
            // Prefer a native conversation when both services return the same channel.
            var chats = conversations.filter { !GraphChatService.isChannel($0.chatID) }
            let indices = Dictionary(uniqueKeysWithValues: chats.enumerated().map { ($0.element.chatID.rawValue, $0.offset) })
            for channel in channels where channel.key.accountID == accountID && channel.kind == .channel {
                let rawID = GraphChatService.channelID(channel.chatID) ?? channel.chatID.rawValue
                if let index = indices[rawID] {
                    let native = chats[index]
                    chats[index] = Conversation(
                        key: native.key, kind: .channel, title: channel.title, subtitle: channel.subtitle,
                        participants: native.participants, lastActivityAt: native.lastActivityAt,
                        unreadCount: native.unreadCount, lastReadMessageID: native.lastReadMessageID
                    )
                } else {
                    chats.append(channel)
                }
            }
            setConversations(chats)
            if selectedConversation == nil, let first = conversations.first {
                selectedChatID = first.chatID
                await fetchMessages(for: Destination(
                    accountID: accountID, sessionGeneration: generation, chatID: first.chatID
                ))
            }
        } catch {
            guard !isSignedOut, sessionGeneration == generation, !(error is CancellationError) else { return }
            channelErrorMessage = error.localizedDescription
        }
    }

    public func hydrateFromCacheOnly() {
        guard !isSignedOut else { return }
        hydrateFromCacheIfAvailable(expectedGeneration: sessionGeneration)
        needsChannelRefresh = service.supportsChannels && !conversations.contains { $0.kind == .channel }
        if !conversations.isEmpty {
            isLoaded = true
        }
    }

    public func loadOlderMessages(for chatID: ChatID) async {
        guard !isSignedOut, !isLoadingOlderMessages(for: chatID), hasMoreMessages(for: chatID) else { return }

        let destination = Destination(
            accountID: accountID,
            sessionGeneration: sessionGeneration,
            chatID: chatID
        )
        let oldestMessageID = messagesByChat[chatID]?.first?.messageID
        isLoadingOlderByChat[chatID] = true
        defer { isLoadingOlderByChat[chatID] = nil }

        do {
            try await loadPage(for: destination, limit: 50, before: oldestMessageID)
            persistCacheIfConfigured()
        } catch {
            handleHistoryError(error, for: destination)
        }
    }

    public func refresh() async {
        guard !isSignedOut else { return }
        await loadWorkspace(initial: false)
    }

    public func selectConversation(_ chatID: ChatID, threadRootMessageID: MessageID? = nil) {
        guard !isSignedOut else { return }
        guard conversationIndexByChatID[chatID] != nil else { return }
        if selectedChatID != chatID { lastErrorMessage = nil }
        selectedChatID = chatID
        if let threadRootMessageID, isDemoService || conversation(for: chatID)?.kind == .channel {
            draftsByChat[chatID, default: DraftState()].replyingToMessageID = threadRootMessageID
        }

        if messagesByChat[chatID] == nil || (!isDemoService && hasMoreMessagesByChat[chatID] == nil) {
            let destination = Destination(
                accountID: accountID,
                sessionGeneration: sessionGeneration,
                chatID: chatID
            )
            let taskID = UUID()
            activeTasks[taskID] = Task { [weak self] in
                guard let self else { return false }
                defer { self.activeTasks[taskID] = nil }
                return await self.fetchMessages(for: destination)
            }
        }

        markFocusedConversationReadIfVisible()
    }

    public func markFocusedConversationReadIfVisible() {
        guard !isSignedOut, let chatID = selectedChatID else { return }
        let key = ConversationKey(accountID: accountID, chatID: chatID)
        guard isConversationFocused(key) else { return }
        if let anchor = scrollAnchorsByChat[chatID], !anchor.isPinnedToBottom {
            return
        }
        markRead(chatID)
    }

    private func markRead(_ chatID: ChatID) {
        guard let index = conversationIndexByChatID[chatID] else { return }
        if let latestID = messagesByChat[chatID]?.last?.messageID,
           conversations[index].lastReadMessageID != latestID {
            conversations[index].lastReadMessageID = latestID
        }
        if conversations[index].unreadCount != 0 {
            conversations[index].unreadCount = 0
        }
        if (unseenBelowCountByChat[chatID] ?? 0) != 0 {
            unseenBelowCountByChat[chatID] = 0
        }
    }

    // MARK: - Sending & Reactions

    @discardableResult
    public func sendDraft(for chatID: ChatID) -> Task<Bool, Never>? {
        guard canSend(in: chatID) else { return nil }
        let currentDraft = draft(for: chatID)
        guard !currentDraft.isEmpty else { return nil }

        let destination = Destination(
            accountID: accountID,
            sessionGeneration: sessionGeneration,
            chatID: chatID,
            threadRootMessageID: currentDraft.replyingToMessageID
        )
        let command = SendReplyCommand(destination: destination, body: currentDraft.text)

        draftsByChat[chatID] = DraftState()
        lastErrorMessage = nil

        pendingSends.append(PendingSend(id: command.id, destination: destination, body: command.body))

        let sendTask = Task<Bool, Never> { [weak self] in
            guard let self else { return false }
            defer {
                self.activeTasks[command.id] = nil
                self.pendingSends.removeAll { $0.id == command.id }
            }
            do {
                let sentMessage = try await self.service.sendReply(command)
                guard !self.isSignedOut, self.sessionGeneration == destination.sessionGeneration else {
                    return false
                }
                self.appendMessageIfNew(sentMessage, into: destination.chatID)
                if let index = self.conversationIndexByChatID[destination.chatID] {
                    self.conversations[index].lastActivityAt = sentMessage.timestamp
                    if self.isConversationFocused(destination.conversationKey) {
                        self.conversations[index].lastReadMessageID = sentMessage.messageID
                        self.conversations[index].unreadCount = 0
                    }
                }
                self.lastErrorMessage = nil
                self.persistCacheIfConfigured()
                return true
            } catch {
                guard !self.isSignedOut, self.sessionGeneration == destination.sessionGeneration else {
                    return false
                }
                if !(error is CancellationError) { self.lastErrorMessage = error.localizedDescription }

                if self.draft(for: chatID).isEmpty {
                    self.draftsByChat[chatID] = currentDraft
                }
                self.persistCacheIfConfigured()
                return false
            }
        }

        activeTasks[command.id] = sendTask
        return sendTask
    }

    @discardableResult
    public func toggleReaction(
        emoji: String,
        on messageID: MessageID,
        in chatID: ChatID
    ) -> Task<Bool, Never>? {
        guard canSend(in: chatID),
              let message = messagesByChat[chatID]?.first(where: { $0.messageID == messageID }),
              pendingReactions.insert(message.key).inserted
        else {
            return nil
        }

        let destination = Destination(
            accountID: accountID,
            sessionGeneration: sessionGeneration,
            chatID: chatID,
            targetMessageID: messageID
        )
        let reactor = ReactionReactor(userID: profile.userID, displayName: profile.userDisplayName)
        let command = ToggleReactionCommand(
            destination: destination,
            messageID: messageID,
            emoji: emoji,
            reactor: reactor,
            snapshot: message
        )

        let wasPresent = message.hasReaction(emoji, from: reactor.userID)
        applyLocalReactionMutation(
            chatID: chatID,
            messageID: messageID,
            emoji: emoji,
            reactor: reactor,
            isAdded: !wasPresent
        )

        let task = Task<Bool, Never> { [weak self] in
            guard let self else { return false }
            defer {
                self.pendingReactions.remove(message.key)
                self.activeTasks[command.id] = nil
            }
            do {
                let updated = try await self.service.toggleReaction(command)
                guard !self.isSignedOut, self.sessionGeneration == destination.sessionGeneration else {
                    return false
                }
                self.replaceMessage(updated, in: destination.chatID)
                self.lastErrorMessage = nil
                self.persistCacheIfConfigured()
                return true
            } catch {
                guard !self.isSignedOut, self.sessionGeneration == destination.sessionGeneration else {
                    return false
                }
                self.applyLocalReactionMutation(
                    chatID: destination.chatID,
                    messageID: messageID,
                    emoji: emoji,
                    reactor: reactor,
                    isAdded: wasPresent
                )
                if !(error is CancellationError) { self.lastErrorMessage = error.localizedDescription }
                return false
            }
        }

        activeTasks[command.id] = task
        return task
    }

    public func reconnect() async {
        guard !isSignedOut else { return }
        let targetGeneration = sessionGeneration
        eventStreamTask?.cancel()
        eventStreamTask = nil
        startEventStreamIfNeeded(generation: targetGeneration)

        do {
            let refreshed = try await service.listConversations(
                accountID: accountID,
                sessionGeneration: targetGeneration
            )
            guard !isSignedOut, sessionGeneration == targetGeneration else { return }

            // Keep cached Graph channels available while discovery runs or fails.
            let cachedChannels = service.supportsChannels ? conversations.filter {
                GraphChatService.isChannel($0.chatID)
            } : []
            setConversations(refreshed.map { conversation in
                guard let existing = self.conversation(for: conversation.chatID) else { return conversation }
                var updated = conversation
                updated.unreadCount = existing.unreadCount
                updated.lastReadMessageID = existing.lastReadMessageID
                return updated
            } + cachedChannels)
            if selectedConversation == nil { selectedChatID = conversations.first?.chatID }
            connectionState = .connected
            lastErrorMessage = nil
            isLoaded = true
            persistCacheIfConfigured()
        } catch {
            handleLoadError(error, generation: targetGeneration)
        }
    }

    public func signOut() {
        sessionGeneration = sessionGeneration.next()
        isSignedOut = true
        connectionState = .signedOut

        eventStreamTask?.cancel()
        eventStreamTask = nil
        for task in activeTasks.values {
            task.cancel()
        }
        activeTasks.removeAll()

        conversations.removeAll()
        conversationIndexByChatID.removeAll()
        messagesByChat.removeAll()
        timelineCacheByChat.removeAll()
        selectedChatID = nil
        draftsByChat.removeAll()
        scrollAnchorsByChat.removeAll()
        unseenBelowCountByChat.removeAll()
        hasMoreMessagesByChat.removeAll()
        isLoadingOlderByChat.removeAll()
        pendingSends.removeAll()
        pendingReactions.removeAll()
        channelErrorMessage = nil
        needsChannelRefresh = false
        mailErrorMessage = nil
        calendarErrorMessage = nil
        seenEventIDsByChat.removeAll()
        seenMessageIDsByChat.removeAll()
        calendarEvents.removeAll()
        selectedCalendarEventID = nil
        calendarLoaded = false
        mailFolders.removeAll()
        mailByFolder.removeAll()
        selectedMailID = nil
        mailSearchQuery = ""
        mailLoaded = false
        lastErrorMessage = nil
        isLoaded = false
        timelineRevision &+= 1

        try? cacheStore?.delete(for: accountID)
    }

    public func handleEvent(_ event: ChatEvent) {
        guard !isSignedOut,
              event.accountID == accountID,
              event.sessionGeneration == sessionGeneration
        else {
            return
        }

        switch event.payload {
        case .connectionChanged(let newState):
            connectionState = newState
            if case .unavailable(let reason) = newState {
                lastErrorMessage = reason
            } else if case .connected = newState {
                lastErrorMessage = nil
            }

        case .reactionUpdated(let messageKey, let emoji, let reactor, let isAdded):
            guard messageKey.accountID == accountID else { return }
            let chatID = messageKey.chatID
            guard seenEventIDsByChat[chatID, default: []].insert(event.eventID).inserted else { return }
            applyLocalReactionMutation(
                chatID: chatID,
                messageID: messageKey.messageID,
                emoji: emoji,
                reactor: reactor,
                isAdded: isAdded
            )
            persistCacheIfConfigured()

        case .messageReceived(let message):
            guard message.key.accountID == accountID else { return }
            let chatID = message.key.chatID

            guard seenEventIDsByChat[chatID, default: []].insert(event.eventID).inserted,
                  appendMessageIfNew(message, into: chatID) else { return }

            if let index = conversationIndexByChatID[chatID] {
                conversations[index].lastActivityAt = message.timestamp
                let conversationTitle = conversations[index].title

                if isConversationFocused(message.key.conversationKey) {
                    let isPinned = scrollAnchorsByChat[chatID]?.isPinnedToBottom ?? true
                    if isPinned {
                        conversations[index].lastReadMessageID = message.messageID
                        conversations[index].unreadCount = 0
                    } else {
                        unseenBelowCountByChat[chatID, default: 0] += 1
                    }
                } else {
                    conversations[index].unreadCount += 1
                    let alert = InAppAlert(
                        accountName: profile.displayName,
                        conversationTitle: conversationTitle,
                        senderName: message.senderName,
                        preview: message.body,
                        destination: Destination(
                            accountID: accountID,
                            sessionGeneration: sessionGeneration,
                            chatID: chatID,
                            threadRootMessageID: message.parentMessageID,
                            targetMessageID: message.messageID
                        ),
                        messageKey: message.key,
                        receivedAt: message.timestamp
                    )
                    onAlert(alert)
                }
            }
            persistCacheIfConfigured()
        }
    }

    // MARK: - Private Helpers

    private func setConversations(_ newList: [Conversation]) {
        var seen: Set<ChatID> = []
        conversations = newList.filter { $0.key.accountID == accountID && seen.insert($0.chatID).inserted }
        conversationIndexByChatID.removeAll(keepingCapacity: true)
        for (index, conversation) in conversations.enumerated() {
            conversationIndexByChatID[conversation.chatID] = index
        }
    }

    func handleLoadError(_ error: Error, generation: SessionGeneration) {
        guard !(error is CancellationError), !isSignedOut, generation == sessionGeneration else { return }
        let message = error.localizedDescription
        lastErrorMessage = message
        switch error as? ChatServiceError {
        case .unavailable, .rateLimited:
            connectionState = .unavailable(message)
        default:
            break
        }
    }

    private func startEventStreamIfNeeded(generation: SessionGeneration) {
        guard eventStreamTask == nil else { return }
        let stream = service.events(accountID: accountID, sessionGeneration: generation)
        eventStreamTask = Task { [weak self] in
            for await event in stream {
                guard let self, !Task.isCancelled else { break }
                self.handleEvent(event)
            }
        }
    }

    @discardableResult
    private func fetchMessages(for destination: Destination) async -> Bool {
        do {
            try await loadPage(for: destination)
            markFocusedConversationReadIfVisible()
            persistCacheIfConfigured()
            return true
        } catch {
            handleHistoryError(error, for: destination)
            return false
        }
    }

    private func handleHistoryError(_ error: Error, for destination: Destination) {
        guard !isSignedOut, sessionGeneration == destination.sessionGeneration,
              selectedChatID == destination.chatID, !(error is CancellationError) else { return }
        lastErrorMessage = error.localizedDescription
    }

    private func loadPage(for destination: Destination, limit: Int = 200, before messageID: MessageID? = nil) async throws {
        let page = try await service.fetchMessages(for: destination, limit: limit, before: messageID)
        guard !isSignedOut, sessionGeneration == destination.sessionGeneration else { throw CancellationError() }
        guard page.conversationKey == destination.conversationKey else {
            throw ChatServiceError.unavailable("The message page belongs to a different conversation.")
        }
        mergeLoadedMessages(page.messages, into: destination.chatID)
        hasMoreMessagesByChat[destination.chatID] = page.hasMore
    }

    private func mergeLoadedMessages(_ incoming: [ChatMessage], into chatID: ChatID) {
        let key = ConversationKey(accountID: accountID, chatID: chatID)
        var messages = messagesByChat[chatID] ?? []
        var indices = Dictionary(uniqueKeysWithValues: messages.enumerated().map { ($0.element.messageID, $0.offset) })
        var changed = messagesByChat[chatID] == nil
        for message in incoming where message.key.conversationKey == key {
            if let index = indices[message.messageID] {
                guard !pendingReactions.contains(message.key), messages[index] != message else { continue }
                messages[index] = message
            } else {
                indices[message.messageID] = messages.count
                seenMessageIDsByChat[chatID, default: []].insert(message.messageID)
                messages.append(message)
            }
            changed = true
        }
        guard changed else { return }
        messages.sort { ($0.timestamp, $0.messageID.rawValue) < ($1.timestamp, $1.messageID.rawValue) }
        messagesByChat[chatID] = messages
        invalidateTimeline(for: chatID)
    }

    @discardableResult
    private func appendMessageIfNew(_ message: ChatMessage, into chatID: ChatID) -> Bool {
        guard message.key.accountID == accountID, message.key.chatID == chatID,
              seenMessageIDsByChat[chatID, default: []].insert(message.messageID).inserted else { return false }
        messagesByChat[chatID, default: []].append(message)
        invalidateTimeline(for: chatID)
        return true
    }

    private func replaceMessage(_ updated: ChatMessage, in chatID: ChatID) {
        guard updated.key.accountID == accountID, updated.key.chatID == chatID,
              let index = messagesByChat[chatID]?.firstIndex(where: { $0.messageID == updated.messageID })
        else { return }
        messagesByChat[chatID]?[index] = updated
        invalidateTimeline(for: chatID)
    }

    private func applyLocalReactionMutation(
        chatID: ChatID,
        messageID: MessageID,
        emoji: String,
        reactor: ReactionReactor,
        isAdded: Bool
    ) {
        guard let index = messagesByChat[chatID]?.firstIndex(where: { $0.messageID == messageID }) else { return }
        messagesByChat[chatID]?[index].setReaction(emoji, from: reactor, isAdded: isAdded)
        invalidateTimeline(for: chatID)
    }

    private func invalidateTimeline(for chatID: ChatID) {
        timelineCacheByChat[chatID] = nil
        timelineRevision &+= 1
    }

    private func hydrateFromCacheIfAvailable(expectedGeneration: SessionGeneration) {
        guard let cacheStore,
              let snapshot = try? cacheStore.load(for: accountID, expectedGeneration: expectedGeneration)
        else {
            return
        }
        setConversations(snapshot.conversations)
        for (chatID, messages) in snapshot.messagesByChat {
            mergeLoadedMessages(messages, into: chatID)
        }
        for (chatID, draft) in snapshot.draftsByChat where draftsByChat[chatID] == nil {
            draftsByChat[chatID] = draft
        }
        if selectedChatID == nil {
            selectedChatID = snapshot.conversations.first?.chatID
        }
        if calendarEvents.isEmpty && !snapshot.calendarEvents.isEmpty {
            calendarEvents = snapshot.calendarEvents
            selectedCalendarEventID = selectedCalendarEventID ?? calendarEvents.first?.eventID
            calendarLoaded = true
        }
        if mailFolders.isEmpty && !snapshot.mailFolders.isEmpty {
            mailFolders = snapshot.mailFolders
            mailByFolder = snapshot.mailByFolder
            if selectedMailFolder == nil {
                selectedMailFolderID = mailFolders.first(where: { $0.kind == .inbox })?.id ?? mailFolders[0].id
            }
            selectedMailID = selectedMailID ?? mailByFolder[selectedMailFolderID]?.first?.messageID
            mailLoaded = true
        }
    }

    func persistCacheIfConfigured() {
        guard let cacheStore, !isSignedOut else { return }
        let snapshot = CachedWorkspaceSnapshot(
            accountID: accountID,
            sessionGeneration: sessionGeneration,
            savedAt: Date(),
            conversations: conversations,
            messagesByChat: messagesByChat,
            draftsByChat: draftsByChat,
            calendarEvents: calendarEvents,
            mailFolders: mailFolders,
            mailByFolder: mailByFolder
        )
        try? cacheStore.save(snapshot)
    }
}
