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
    public var selectedThreadRootIDByChat: [ChatID: MessageID] = [:]
    public var draftsByChat: [ChatID: DraftState] = [:]
    public var scrollAnchorsByChat: [ChatID: ScrollAnchor] = [:]
    public private(set) var unseenBelowCountByChat: [ChatID: Int] = [:]
    public private(set) var hasMoreMessagesByChat: [ChatID: Bool] = [:]
    public private(set) var isLoadingOlderByChat: [ChatID: Bool] = [:]
    public private(set) var pendingSends: [PendingSend] = []
    public private(set) var lastErrorMessage: String?
    public private(set) var isLoaded: Bool = false
    public private(set) var isSignedOut: Bool = false
    public private(set) var timelineRevision: UInt64 = 0

    @ObservationIgnored private let service: any ChatService
    @ObservationIgnored private let cacheStore: (any AccountCacheStore)?
    @ObservationIgnored private let isConversationFocused: @MainActor (ConversationKey) -> Bool
    @ObservationIgnored private let onAlert: @MainActor (InAppAlert) -> Void

    @ObservationIgnored private var conversationIndexByChatID: [ChatID: Int] = [:]
    @ObservationIgnored private var timelineCacheByChat: [ChatID: TimelineSnapshot] = [:]
    @ObservationIgnored private var seenEventIDsByChat: [ChatID: Set<EventID>] = [:]
    @ObservationIgnored private var seenMessageIDsByChat: [ChatID: Set<MessageID>] = [:]
    @ObservationIgnored private var eventStreamTask: Task<Void, Never>?
    @ObservationIgnored private var activeTasks: [UUID: Task<Void, Never>] = [:]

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
    }

    // MARK: - Computed Helpers

    public var isReadOnly: Bool {
        service.isReadOnly
    }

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
        var result: [Conversation] = []
        result.reserveCapacity(conversations.count)
        for kind in ConversationKind.allCases {
            for conv in conversations where conv.kind == kind {
                result.append(conv)
            }
        }
        return result
    }

    public var unreadConversationIDs: [ChatID] {
        orderedConversations.compactMap { $0.unreadCount > 0 ? $0.chatID : nil }
    }

    public func conversation(for chatID: ChatID) -> Conversation? {
        if let idx = conversationIndexByChatID[chatID], idx < conversations.count, conversations[idx].chatID == chatID {
            return conversations[idx]
        }
        return conversations.first(where: { $0.chatID == chatID })
    }

    public func conversations(of kind: ConversationKind) -> [Conversation] {
        conversations.filter { $0.kind == kind }
    }

    public func messages(for chatID: ChatID) -> [ChatMessage] {
        messagesByChat[chatID] ?? []
    }

    public func topLevelMessages(for chatID: ChatID) -> [ChatMessage] {
        messages(for: chatID).filter { $0.parentMessageID == nil }
    }

    public func threadReplies(for chatID: ChatID, rootMessageID: MessageID) -> [ChatMessage] {
        messages(for: chatID).filter { $0.parentMessageID == rootMessageID }
    }

    public func timelineSnapshot(for chatID: ChatID) -> TimelineSnapshot {
        if let cached = timelineCacheByChat[chatID] {
            return cached
        }
        let all = messagesByChat[chatID] ?? []
        guard !all.isEmpty else {
            timelineCacheByChat[chatID] = .empty
            return .empty
        }

        var topLevel: [ChatMessage] = []
        var repliesByRoot: [MessageID: [ChatMessage]] = [:]
        topLevel.reserveCapacity(all.count)

        for message in all {
            if let parentID = message.parentMessageID {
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
        var current = draftsByChat[chatID] ?? DraftState()
        current.text = text
        draftsByChat[chatID] = current
        persistCacheIfConfigured()
    }

    public func setReplyingTo(_ messageID: MessageID?, for chatID: ChatID) {
        var current = draftsByChat[chatID] ?? DraftState()
        current.replyingToMessageID = messageID
        draftsByChat[chatID] = current
        if let messageID {
            selectedThreadRootIDByChat[chatID] = messageID
        } else {
            selectedThreadRootIDByChat.removeValue(forKey: chatID)
        }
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
        let lastID = messagesByChat[chatID]?.last?.messageID
        scrollAnchorsByChat[chatID] = ScrollAnchor(
            messageID: lastID,
            offsetFromBottom: 0,
            isPinnedToBottom: true
        )
        unseenBelowCountByChat[chatID] = 0
        if selectedChatID == chatID {
            markFocusedConversationReadIfVisible()
        }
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
            let candidateIdx = ((startIndex + offset * step) % count + count) % count
            let candidate = ordered[candidateIdx]
            if candidate.unreadCount > 0 {
                return candidate.chatID
            }
        }
        return nil
    }

    public func markConversationRead(_ chatID: ChatID) {
        guard !isSignedOut, let index = conversationIndex(for: chatID) else { return }
        if let latestID = messagesByChat[chatID]?.last?.messageID {
            conversations[index].lastReadMessageID = latestID
        }
        if conversations[index].unreadCount != 0 {
            conversations[index].unreadCount = 0
        }
        unseenBelowCountByChat[chatID] = 0
        persistCacheIfConfigured()
    }

    public func searchMessages(matching query: String, limit: Int = 50) -> [MessageSearchResult] {
        guard !isSignedOut else { return [] }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var matches: [MessageSearchResult] = []
        for conversation in conversations {
            let messages = messagesByChat[conversation.chatID] ?? []
            for message in messages {
                let bodyMatches = message.body.localizedCaseInsensitiveContains(trimmed)
                let senderMatches = message.senderName.localizedCaseInsensitiveContains(trimmed)
                guard bodyMatches || senderMatches else { continue }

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

        matches.sort { lhs, rhs in
            if lhs.timestamp != rhs.timestamp {
                return lhs.timestamp > rhs.timestamp
            }
            return lhs.id.messageID.rawValue > rhs.id.messageID.rawValue
        }

        if matches.count > limit {
            return Array(matches.prefix(limit))
        }
        return matches
    }

    // MARK: - Loading & Lifecycle

    public func loadInitial() async {
        guard !isSignedOut else { return }
        let targetAccountID = accountID
        let targetGeneration = sessionGeneration

        hydrateFromCacheIfAvailable(expectedGeneration: targetGeneration)
        startEventStreamIfNeeded(generation: targetGeneration)

        do {
            let loadedConversations = try await service.listConversations(
                accountID: targetAccountID,
                sessionGeneration: targetGeneration
            )
            guard !isSignedOut, sessionGeneration == targetGeneration else { return }

            setConversations(loadedConversations)
            if selectedChatID == nil || conversationIndex(for: selectedChatID!) == nil {
                selectedChatID = loadedConversations.first?.chatID
            }

            for conversation in loadedConversations {
                let destination = Destination(
                    accountID: targetAccountID,
                    sessionGeneration: targetGeneration,
                    chatID: conversation.chatID
                )
                let page = try await service.fetchMessages(for: destination, limit: 200)
                guard !isSignedOut, sessionGeneration == targetGeneration else { return }
                mergeLoadedMessages(page.messages, into: destination.chatID)
                hasMoreMessagesByChat[destination.chatID] = page.hasMore
            }

            connectionState = .connected
            isLoaded = true
            lastErrorMessage = nil
            markFocusedConversationReadIfVisible()
            persistCacheIfConfigured()
        } catch is CancellationError {
            return
        } catch let error as ChatServiceError {
            guard !isSignedOut, sessionGeneration == targetGeneration else { return }
            applyServiceError(error)
        } catch {
            guard !isSignedOut, sessionGeneration == targetGeneration else { return }
            lastErrorMessage = error.localizedDescription
        }
    }

    public func hydrateFromCacheOnly() {
        guard !isSignedOut else { return }
        hydrateFromCacheIfAvailable(expectedGeneration: sessionGeneration)
        if !conversations.isEmpty {
            isLoaded = true
        }
    }

    public func loadOlderMessages(for chatID: ChatID) async {
        guard !isSignedOut else { return }
        guard !(isLoadingOlderByChat[chatID] ?? false) else { return }
        guard hasMoreMessagesByChat[chatID] == true else { return }

        // Capture full destination and oldest loaded message BEFORE awaiting.
        let destination = Destination(
            accountID: accountID,
            sessionGeneration: sessionGeneration,
            chatID: chatID
        )
        let oldestMessageID = messagesByChat[chatID]?.first?.messageID
        isLoadingOlderByChat[chatID] = true
        defer { isLoadingOlderByChat[chatID] = false }

        do {
            let page = try await service.fetchMessages(for: destination, limit: 50, before: oldestMessageID)
            guard !isSignedOut, sessionGeneration == destination.sessionGeneration else { return }
            mergeLoadedMessages(page.messages, into: destination.chatID)
            hasMoreMessagesByChat[destination.chatID] = page.hasMore
            persistCacheIfConfigured()
        } catch is CancellationError {
            return
        } catch let error as ChatServiceError {
            guard !isSignedOut, sessionGeneration == destination.sessionGeneration else { return }
            applyServiceError(error)
        } catch {
            guard !isSignedOut, sessionGeneration == destination.sessionGeneration else { return }
            lastErrorMessage = error.localizedDescription
        }
    }

    public func refresh() async {
        guard !isSignedOut else { return }
        await reconnect()
        if let chatID = selectedChatID {
            let destination = Destination(
                accountID: accountID,
                sessionGeneration: sessionGeneration,
                chatID: chatID
            )
            await fetchMessages(for: destination)
        }
    }

    public func selectConversation(_ chatID: ChatID, threadRootMessageID: MessageID? = nil) {
        guard !isSignedOut else { return }
        guard conversationIndex(for: chatID) != nil else { return }
        selectedChatID = chatID
        if let threadRootMessageID {
            selectedThreadRootIDByChat[chatID] = threadRootMessageID
            var currentDraft = draftsByChat[chatID] ?? DraftState()
            currentDraft.replyingToMessageID = threadRootMessageID
            draftsByChat[chatID] = currentDraft
        }

        if messagesByChat[chatID] == nil {
            let destination = Destination(
                accountID: accountID,
                sessionGeneration: sessionGeneration,
                chatID: chatID
            )
            let taskID = UUID()
            let task = Task { [weak self] in
                guard let self else { return }
                await self.fetchMessages(for: destination)
                self.activeTasks.removeValue(forKey: taskID)
            }
            activeTasks[taskID] = task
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
        guard let index = conversationIndex(for: chatID) else { return }

        if let latestID = messagesByChat[chatID]?.last?.messageID {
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
        guard !isSignedOut else { return nil }
        let currentDraft = draft(for: chatID)
        let trimmed = currentDraft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Capture full destination and body BEFORE starting async work.
        let destination = Destination(
            accountID: accountID,
            sessionGeneration: sessionGeneration,
            chatID: chatID,
            threadRootMessageID: currentDraft.replyingToMessageID
        )
        let body = currentDraft.text
        let command = SendReplyCommand(destination: destination, body: body)

        draftsByChat[chatID] = DraftState(text: "", replyingToMessageID: nil)
        selectedThreadRootIDByChat.removeValue(forKey: chatID)
        lastErrorMessage = nil

        let pending = PendingSend(id: command.id, destination: destination, body: body)
        pendingSends.append(pending)

        let taskID = command.id
        let sendTask = Task<Bool, Never> { [weak self] in
            guard let self else { return false }
            defer {
                self.activeTasks.removeValue(forKey: taskID)
            }
            do {
                let sentMessage = try await self.service.sendReply(command)
                guard !self.isSignedOut, self.sessionGeneration == destination.sessionGeneration else {
                    return false
                }
                self.pendingSends.removeAll { $0.id == command.id }
                self.appendMessageIfNew(sentMessage, into: destination.chatID)
                if let index = self.conversationIndex(for: destination.chatID) {
                    self.conversations[index].lastActivityAt = sentMessage.timestamp
                    if self.isConversationFocused(destination.conversationKey) {
                        self.conversations[index].lastReadMessageID = sentMessage.messageID
                        self.conversations[index].unreadCount = 0
                    }
                }
                self.lastErrorMessage = nil
                self.persistCacheIfConfigured()
                return true
            } catch is CancellationError {
                return false
            } catch {
                guard !self.isSignedOut, self.sessionGeneration == destination.sessionGeneration else {
                    return false
                }
                self.pendingSends.removeAll { $0.id == command.id }
                self.lastErrorMessage = error.localizedDescription

                // Restore failed draft ONLY if the user has not typed a newer edit in this chat.
                let latestDraft = self.draftsByChat[destination.chatID] ?? DraftState()
                if latestDraft.isEmpty {
                    self.draftsByChat[destination.chatID] = DraftState(
                        text: body,
                        replyingToMessageID: destination.threadRootMessageID
                    )
                }
                self.persistCacheIfConfigured()
                return false
            }
        }

        activeTasks[taskID] = Task { _ = await sendTask.value }
        return sendTask
    }

    @discardableResult
    public func toggleReaction(
        emoji: String,
        on messageID: MessageID,
        in chatID: ChatID
    ) -> Task<Bool, Never>? {
        guard !isSignedOut else { return nil }
        guard let list = messagesByChat[chatID],
              let messageIndex = list.firstIndex(where: { $0.messageID == messageID })
        else {
            return nil
        }

        // Capture destination and reactor BEFORE starting async work.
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
            reactor: reactor
        )

        let wasPresent = list[messageIndex].reactions.first(where: { $0.emoji == emoji })?.contains(userID: reactor.userID) ?? false
        applyLocalReactionMutation(
            chatID: chatID,
            messageID: messageID,
            emoji: emoji,
            reactor: reactor,
            isAdded: !wasPresent
        )

        let taskID = command.id
        let task = Task<Bool, Never> { [weak self] in
            guard let self else { return false }
            defer {
                self.activeTasks.removeValue(forKey: taskID)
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
            } catch is CancellationError {
                return false
            } catch {
                guard !self.isSignedOut, self.sessionGeneration == destination.sessionGeneration else {
                    return false
                }
                // Roll back optimistic mutation on failure.
                self.applyLocalReactionMutation(
                    chatID: destination.chatID,
                    messageID: messageID,
                    emoji: emoji,
                    reactor: reactor,
                    isAdded: wasPresent
                )
                self.lastErrorMessage = error.localizedDescription
                return false
            }
        }

        activeTasks[taskID] = Task { _ = await task.value }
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

            var merged: [Conversation] = []
            merged.reserveCapacity(refreshed.count)
            for conv in refreshed {
                if let existing = conversation(for: conv.chatID) {
                    var updated = conv
                    updated.unreadCount = existing.unreadCount
                    updated.lastReadMessageID = existing.lastReadMessageID
                    merged.append(updated)
                } else {
                    merged.append(conv)
                }
            }
            setConversations(merged)
            connectionState = .connected
            lastErrorMessage = nil
            isLoaded = true
            persistCacheIfConfigured()
        } catch is CancellationError {
            return
        } catch let error as ChatServiceError {
            guard !isSignedOut, sessionGeneration == targetGeneration else { return }
            applyServiceError(error)
        } catch {
            guard !isSignedOut, sessionGeneration == targetGeneration else { return }
            lastErrorMessage = error.localizedDescription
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
        selectedThreadRootIDByChat.removeAll()
        draftsByChat.removeAll()
        scrollAnchorsByChat.removeAll()
        unseenBelowCountByChat.removeAll()
        hasMoreMessagesByChat.removeAll()
        isLoadingOlderByChat.removeAll()
        pendingSends.removeAll()
        seenEventIDsByChat.removeAll()
        seenMessageIDsByChat.removeAll()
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
            if seenEventIDsByChat[chatID, default: []].contains(event.eventID) {
                return
            }
            seenEventIDsByChat[chatID, default: []].insert(event.eventID)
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

            if seenEventIDsByChat[chatID, default: []].contains(event.eventID) {
                return
            }
            if seenMessageIDsByChat[chatID, default: []].contains(message.messageID) {
                seenEventIDsByChat[chatID, default: []].insert(event.eventID)
                return
            }

            seenEventIDsByChat[chatID, default: []].insert(event.eventID)
            appendMessageIfNew(message, into: chatID)

            if let index = conversationIndex(for: chatID) {
                conversations[index].lastActivityAt = message.timestamp
                let conversationTitle = conversations[index].title

                if isConversationFocused(message.key.conversationKey) {
                    let isPinned = scrollAnchorsByChat[chatID]?.isPinnedToBottom ?? true
                    if isPinned {
                        conversations[index].lastReadMessageID = message.messageID
                        conversations[index].unreadCount = 0
                    } else {
                        // Preserve reading position while scrolled up; track unseen messages below.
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

    private func conversationIndex(for chatID: ChatID) -> Int? {
        if let idx = conversationIndexByChatID[chatID], idx < conversations.count, conversations[idx].chatID == chatID {
            return idx
        }
        return conversations.firstIndex(where: { $0.chatID == chatID })
    }

    private func setConversations(_ newList: [Conversation]) {
        conversations = newList
        var map: [ChatID: Int] = [:]
        map.reserveCapacity(newList.count)
        for (idx, conv) in newList.enumerated() {
            map[conv.chatID] = idx
        }
        conversationIndexByChatID = map
    }

    private func applyServiceError(_ error: ChatServiceError) {
        switch error {
        case .unavailable(let reason):
            connectionState = .unavailable(reason)
            lastErrorMessage = reason
        case .rateLimited:
            connectionState = .unavailable(error.localizedDescription)
            lastErrorMessage = error.localizedDescription
        default:
            lastErrorMessage = error.localizedDescription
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

    private func fetchMessages(for destination: Destination) async {
        do {
            let page = try await service.fetchMessages(for: destination, limit: 200)
            guard !isSignedOut, sessionGeneration == destination.sessionGeneration else { return }
            mergeLoadedMessages(page.messages, into: destination.chatID)
            hasMoreMessagesByChat[destination.chatID] = page.hasMore
            markFocusedConversationReadIfVisible()
            persistCacheIfConfigured()
        } catch is CancellationError {
            return
        } catch let error as ChatServiceError {
            guard !isSignedOut, sessionGeneration == destination.sessionGeneration else { return }
            applyServiceError(error)
        } catch {
            guard !isSignedOut, sessionGeneration == destination.sessionGeneration else { return }
            lastErrorMessage = error.localizedDescription
        }
    }

    private func mergeLoadedMessages(_ incoming: [ChatMessage], into chatID: ChatID) {
        var existing = messagesByChat[chatID] ?? []
        var seen = seenMessageIDsByChat[chatID] ?? Set(existing.map(\.messageID))
        var changed = false
        for message in incoming where message.key.accountID == accountID {
            if seen.insert(message.messageID).inserted {
                existing.append(message)
                changed = true
            }
        }
        if changed || messagesByChat[chatID] == nil {
            existing.sort { lhs, rhs in
                if lhs.timestamp != rhs.timestamp {
                    return lhs.timestamp < rhs.timestamp
                }
                return lhs.messageID.rawValue < rhs.messageID.rawValue
            }
            seenMessageIDsByChat[chatID] = seen
            messagesByChat[chatID] = existing
            timelineCacheByChat.removeValue(forKey: chatID)
            timelineRevision &+= 1
        }
    }

    private func appendMessageIfNew(_ message: ChatMessage, into chatID: ChatID) {
        guard message.key.accountID == accountID else { return }
        var seen = seenMessageIDsByChat[chatID] ?? Set((messagesByChat[chatID] ?? []).map(\.messageID))
        guard seen.insert(message.messageID).inserted else { return }
        seenMessageIDsByChat[chatID] = seen
        messagesByChat[chatID, default: []].append(message)
        timelineCacheByChat.removeValue(forKey: chatID)
        timelineRevision &+= 1
    }

    private func replaceMessage(_ updated: ChatMessage, in chatID: ChatID) {
        guard updated.key.accountID == accountID,
              var list = messagesByChat[chatID],
              let idx = list.firstIndex(where: { $0.messageID == updated.messageID })
        else {
            return
        }
        list[idx] = updated
        messagesByChat[chatID] = list
        timelineCacheByChat.removeValue(forKey: chatID)
        timelineRevision &+= 1
    }

    private func applyLocalReactionMutation(
        chatID: ChatID,
        messageID: MessageID,
        emoji: String,
        reactor: ReactionReactor,
        isAdded: Bool
    ) {
        guard var list = messagesByChat[chatID],
              let idx = list.firstIndex(where: { $0.messageID == messageID })
        else {
            return
        }
        var message = list[idx]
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
        list[idx] = message
        messagesByChat[chatID] = list
        timelineCacheByChat.removeValue(forKey: chatID)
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
    }

    private func persistCacheIfConfigured() {
        guard let cacheStore, !isSignedOut else { return }
        let snapshot = CachedWorkspaceSnapshot(
            accountID: accountID,
            sessionGeneration: sessionGeneration,
            savedAt: Date(),
            conversations: conversations,
            messagesByChat: messagesByChat,
            draftsByChat: draftsByChat
        )
        try? cacheStore.save(snapshot)
    }
}
