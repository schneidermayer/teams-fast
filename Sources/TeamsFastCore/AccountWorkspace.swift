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
    @ObservationIgnored private var lastViewed: [WorkspaceSection: ChatID] = [:]
    public private(set) var selectedChatID: ChatID? {
        didSet {
            guard let chat = selectedConversation else { return }
            lastViewed[chat.section] = chat.chatID
            if chat.kind != .channel { lastViewed[.chat] = chat.chatID }
        }
    }
    public var selectedThreadRootIDByChat: [ChatID: MessageID] {
        draftsByChat.compactMapValues(\.replyingToMessageID)
    }
    public var activeSection: WorkspaceSection = .chat
    public private(set) var favoriteChatIDs = Set<ChatID>()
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

    public internal(set) var calendarEvents: [CalendarEvent] = []
    public var selectedCalendarEventID: CalendarEventID?
    public var calendarViewMode: CalendarViewMode = .week
    public var calendarFocusDate: Date = DemoFixtures.baseDate
    public internal(set) var isLoadingCalendar: Bool = false
    var loadedCalendarRange: DateInterval?

    public internal(set) var mailFolders: [MailFolder] = []
    public var selectedMailFolderID: MailFolderID = .inbox
    public internal(set) var mailByFolder: [MailFolderID: [MailMessage]] = [:]
    public var selectedMailID: MailMessageID?
    public var mailFilter: MailFilter = .all
    public var mailSearchQuery: String = ""
    public internal(set) var isLoadingMail: Bool = false
    public internal(set) var isMarkingMailRead = false
    public internal(set) var mailLoaded: Bool = false
    var mailNextPage: [MailFolderID: URL] = [:]
    var loadingFolders: Set<MailFolderID> = []

    @ObservationIgnored let service: any ChatService
    @ObservationIgnored private let cacheStore: (any AccountCacheStore)?
    @ObservationIgnored private let isConversationFocused: @MainActor (ConversationKey) -> Bool
    @ObservationIgnored private let onAlert: @MainActor (InAppAlert) -> Void
    @ObservationIgnored private let onRead: @MainActor (Set<ChatID>) -> Void

    @ObservationIgnored private var conversationIndexByChatID: [ChatID: Int] = [:]
    @ObservationIgnored private var timelineCacheByChat: [ChatID: TimelineSnapshot] = [:]
    @ObservationIgnored private var seenEventIDsByChat: [ChatID: Set<EventID>] = [:]
    @ObservationIgnored private var seenMessageIDsByChat: [ChatID: Set<MessageID>] = [:]
    @ObservationIgnored private var pendingReactions: [MessageKey: [String: UUID]] = [:]
    private var rosters: [ChatID: [Mention]] = [:]
    @ObservationIgnored private var lastChatRefresh: Date?
    @ObservationIgnored private var draftSave: Task<Void, Never>?
    @ObservationIgnored private var loadingChats = Set<ChatID>()
    @ObservationIgnored private var photos: [GraphChatService.PhotoID: Task<Data?, Never>] = [:]
    public private(set) var canLoadPhotos = false
    var presenceByUser: [UserID: UserPresence] = [:]
    @ObservationIgnored var nextPresenceRefresh = ContinuousClock.now
    @ObservationIgnored var presenceExpiry: Task<Void, Never>?
    @ObservationIgnored var demoPreference: UserPresence?
    @ObservationIgnored var presenceRevision = 0
    public internal(set) var isSettingStatus = false
    var presenceReader: GraphChatService?
    public internal(set) var presenceError: String?
    public internal(set) var statusError: String?
    public internal(set) var keepGreenEnabled = false
    public internal(set) var isUpdatingKeepGreen = false
    public internal(set) var keepGreenError: String?
    @ObservationIgnored var keepGreenTask: Task<Void, Never>?
    @ObservationIgnored private var eventStreamTask: Task<Void, Never>?
    @ObservationIgnored var activeTasks: [UUID: Task<Bool, Never>] = [:]

    public init(
        profile: AccountProfile,
        sessionGeneration: SessionGeneration,
        service: any ChatService,
        cacheStore: (any AccountCacheStore)? = nil,
        isConversationFocused: @escaping @MainActor (ConversationKey) -> Bool,
        onAlert: @escaping @MainActor (InAppAlert) -> Void,
        onRead: @escaping @MainActor (Set<ChatID>) -> Void = { _ in }
    ) {
        self.profile = profile
        self.sessionGeneration = sessionGeneration
        self.service = service
        needsChannelRefresh = service.supportsChannels
        self.cacheStore = cacheStore
        self.isConversationFocused = isConversationFocused
        self.onAlert = onAlert
        self.onRead = onRead
        if let demo = service as? DemoChatService, demo.profile.id == profile.id {
            presenceByUser = demo.presence
        } else {
            self.calendarFocusDate = Date()
        }
    }

    public var isWorkAccount: Bool { !isSignedOut && !isDemoService }
    public var supportsChannels: Bool { service.supportsChannels }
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

    public func contactID(for email: String?) -> UserID? {
        guard let email, !email.isEmpty else { return nil }
        if profile.userEmail?.caseInsensitiveCompare(email) == .orderedSame { return profile.userID }
        return conversations.first {
            $0.kind == .direct && $0.callRecipients?.first?.caseInsensitiveCompare(email) == .orderedSame
        }?.peerID
    }

    public func profilePhoto(for userID: UserID) async -> Data? {
        await photo(for: .user(userID))
    }

    public func teamPhoto(for teamID: String) async -> Data? {
        guard supportsChannels else { return nil }
        return await photo(for: .team(teamID))
    }

    private func photo(for id: GraphChatService.PhotoID) async -> Data? {
        guard canLoadPhotos, !isSignedOut, let graph = service as? GraphChatService else { return nil }
        if photos[id] == nil {
            photos[id] = Task { try? await graph.photo(for: id) }
        }
        let data = await photos[id]?.value
        return isSignedOut || Task.isCancelled ? nil : data
    }

    public func callRecipients(for chatID: ChatID) async throws -> [String] {
        guard !isSignedOut, let chat = conversation(for: chatID), chat.kind != .channel,
              let graph = service as? GraphChatService else { return [] }
        if let addresses = chat.callRecipients, !addresses.isEmpty { return addresses }
        let destination = Destination(accountID: accountID, sessionGeneration: sessionGeneration, chatID: chatID)
        let addresses = try await graph.callRecipients(for: destination)
        guard !isSignedOut else { throw CancellationError() }
        return addresses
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

    public var hasUnreadConversations: Bool {
        conversations.contains { $0.unreadCount > 0 } || unseenBelowCountByChat.values.contains { $0 > 0 }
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

    public func preview(for chat: Conversation) -> String? {
        guard let last = messagesByChat[chat.chatID]?.last else { return chat.preview }
        if chat.lastActivityAt > last.timestamp, let preview = chat.preview { return preview }
        let sender = last.isFromCurrentUser ? "You: " : (chat.kind == .group ? last.senderName + ": " : "")
        return sender + last.body.prefix(160).replacingOccurrences(of: "\n", with: " ")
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

    public func toggleFavorite(_ key: ConversationKey) {
        guard !isSignedOut, key.accountID == accountID,
              let chat = conversation(for: key.chatID), chat.kind != .channel else { return }
        if !favoriteChatIDs.insert(key.chatID).inserted { favoriteChatIDs.remove(key.chatID) }
        persistCacheIfConfigured()
    }

    public func draft(for chatID: ChatID) -> DraftState {
        draftsByChat[chatID] ?? DraftState()
    }

    public func setDraftText(_ text: String, for chatID: ChatID) {
        guard !isSignedOut, draftsByChat[chatID]?.text != text else { return }
        draftsByChat[chatID, default: DraftState()].edit(text)
        guard cacheStore != nil else { return }
        draftSave?.cancel()
        draftSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled { self?.flushDrafts() }
        }
    }

    public func flushDrafts() {
        if draftSave != nil { persistCacheIfConfigured() }
    }

    public func participantNames(in chat: Conversation) -> [String] {
        guard !isSignedOut, chat.key.accountID == accountID else { return [] }
        if !chat.participants.isEmpty { return chat.participants }
        return rosters[chat.chatID]?.map(\.displayName) ?? []
    }

    public func loadParticipants(in key: ConversationKey) async {
        guard !isSignedOut, key.accountID == accountID,
              let chat = conversation(for: key.chatID), chat.kind == .group, chat.participants.isEmpty else { return }
        _ = try? await loadRoster(in: key.chatID)
    }

    public func mentionCandidates(in chatID: ChatID) async throws -> [Mention] {
        guard canSend(in: chatID), let chat = conversation(for: chatID) else { return [] }
        if let peer = chat.peerID, peer != profile.userID, chat.title != "Direct Chat" {
            return [Mention(userID: peer, displayName: chat.title)]
        }
        return try await loadRoster(in: chatID)
    }

    private func loadRoster(in chatID: ChatID) async throws -> [Mention] {
        if let roster = rosters[chatID] { return roster }
        let destination = Destination(accountID: accountID, sessionGeneration: sessionGeneration, chatID: chatID)
        let senders = messages(for: chatID).reversed().compactMap { message -> Mention? in
            guard !message.isFromCurrentUser, let id = message.senderID else { return nil }
            return Mention(userID: id, displayName: message.senderName)
        }
        let members: [Mention]
        do {
            members = try await service.mentionCandidates(for: destination)
        } catch {
            guard !senders.isEmpty else { throw error }
            members = []
        }
        guard !isSignedOut, destination.sessionGeneration == sessionGeneration else { return [] }
        var seen: Set<UserID> = [profile.userID]
        let people = (members.isEmpty ? senders : members).filter { !$0.displayName.isEmpty && seen.insert($0.userID).inserted }
        if !people.isEmpty { rosters[chatID] = people }
        return people
    }

    public func insertMention(_ mention: Mention, in chatID: ChatID) {
        guard canSend(in: chatID), conversation(for: chatID)?.peerID == mention.userID
            || rosters[chatID]?.contains(mention) == true else { return }
        draftsByChat[chatID]?.insert(mention)
        persistCacheIfConfigured()
    }

    public var mentionsOfMe: [ChatMessage] {
        messagesByChat.values.joined().filter {
            !$0.isFromCurrentUser && $0.mentions?.contains { $0.userID == profile.userID } == true
                && conversation(for: $0.key.chatID) != nil
        }.sorted { $0.timestamp > $1.timestamp }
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
        guard let chat = conversation(for: chatID) else { return }
        markConversationsRead([chat])
    }

    public func markAllRead() {
        markConversationsRead(conversations.filter { $0.unreadCount > 0 || unseenBelowCount(for: $0.chatID) > 0 })
    }

    private func markConversationsRead(_ chats: [Conversation]) {
        guard !isSignedOut, !chats.isEmpty else { return }
        for chat in chats { markRead(chat.chatID) }
        onRead(Set(chats.map(\.chatID)))
        persistCacheIfConfigured()

        guard let graph = service as? GraphChatService, graph.configuration.canMarkChatRead else { return }
        let generation = sessionGeneration
        let taskID = UUID()
        activeTasks[taskID] = Task { [weak self] in
            guard let self else { return false }
            defer { self.activeTasks[taskID] = nil }
            do {
                for chat in chats where chat.kind != .channel {
                    guard !self.isSignedOut, self.sessionGeneration == generation, !Task.isCancelled else { return false }
                    guard let current = self.conversation(for: chat.chatID),
                          current.lastActivityAt == chat.lastActivityAt, current.unreadCount == 0 else { continue }
                    try await graph.markChatRead(Destination(
                        accountID: self.accountID, sessionGeneration: generation, chatID: chat.chatID
                    ))
                }
                return true
            } catch {
                guard !self.isSignedOut, self.sessionGeneration == generation, !Task.isCancelled else { return false }
                self.lastErrorMessage = "Marked as read locally. Teams sync stopped. \(error.localizedDescription)"
                return false
            }
        }
    }

    public func searchMessages(matching query: String, in chatID: ChatID? = nil, limit: Int = 50) -> [MessageSearchResult] {
        guard !isSignedOut else { return [] }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }

        var matches: [MessageSearchResult] = []
        var cutoff = Date.distantPast
        for conversation in conversations where chatID == nil || chatID == conversation.chatID {
            for message in messages(for: conversation.chatID).reversed() {
                guard message.timestamp >= cutoff else { continue }
                guard message.body.localizedStandardContains(trimmed) ||
                      message.senderName.localizedStandardContains(trimmed) else { continue }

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
                // Bound sorting and skip older messages even when events arrived out of order.
                if matches.count / 2 >= limit {
                    matches.sort(by: MessageSearchResult.newestFirst)
                    matches.removeSubrange(limit...)
                    cutoff = matches[limit - 1].timestamp
                }
            }
        }

        matches.sort(by: MessageSearchResult.newestFirst)
        return Array(matches.prefix(limit))
    }

    // MARK: - Loading & Lifecycle

    public func loadInitial() async {
        guard !isSignedOut else { return }
        hydrateFromCacheIfAvailable(expectedGeneration: sessionGeneration)
        if isDemoService {
            await reconnect()
            for chat in conversations where !isSignedOut {
                await fetchMessages(for: Destination(
                    accountID: accountID, sessionGeneration: sessionGeneration, chatID: chat.chatID
                ))
            }
            await loadCalendar()
            await loadMail()
        } else {
            await refresh()
        }
    }

    public func refreshChatsIfStale() async {
        guard activeSection.isChat, isWorkAccount, let lastChatRefresh,
              Date().timeIntervalSince(lastChatRefresh) >= 60 else { return }
        await refresh()
    }

    public func refresh() async {
        guard !isSignedOut, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        switch activeSection {
        case .calendar: await loadCalendar()
        case .mail: await loadMail()
        default:
            lastChatRefresh = Date()
            await reconnect()
            guard !isSignedOut else { return }
            if let chatID = selectedConversation?.chatID, connectionState.isConnected {
                await fetchMessages(for: Destination(accountID: accountID, sessionGeneration: sessionGeneration, chatID: chatID))
            }
            persistCacheIfConfigured()
        }
    }

    public func loadChannels() async {
        guard !isSignedOut, supportsChannels, !isLoadingChannels else { return }
        let generation = sessionGeneration
        needsChannelRefresh = false
        isLoadingChannels = true
        defer { isLoadingChannels = false }
        do {
            let channels = try await service.listChannels(accountID: accountID, sessionGeneration: generation)
            guard !isSignedOut, sessionGeneration == generation else { return }
            channelErrorMessage = nil
            canLoadPhotos = !isDemoService
            var chats = conversations.filter { !GraphChatService.isChannel($0.chatID) }
            let indices = Dictionary(uniqueKeysWithValues: chats.enumerated().map { ($0.element.chatID.rawValue, $0.offset) })
            for channel in channels where channel.key.accountID == accountID && channel.kind == .channel {
                let rawID = GraphChatService.channelID(channel.chatID) ?? channel.chatID.rawValue
                if let index = indices[rawID] {
                    chats[index].title = channel.title
                    chats[index].subtitle = channel.subtitle
                    chats[index].teamID = channel.teamID
                } else {
                    chats.append(channel)
                }
            }
            setConversations(chats)
            persistCacheIfConfigured()
            if activeSection == .chat, selectedConversation == nil, let first = conversations.first {
                if first.kind == .channel { activeSection = .channels }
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

    public func showSection(_ section: WorkspaceSection) {
        guard !isSignedOut else { return }
        activeSection = section
        guard section.isChat else { return }
        let previous = lastViewed[section].flatMap { conversation(for: $0) }
        if let previous, section.includes(previous) {
            selectConversation(previous.chatID)
        } else {
            selectedChatID = nil
        }
        if section == .channels && needsChannelRefresh {
            Task { await loadChannels() }
        }
    }

    public func selectConversation(_ chatID: ChatID) {
        guard !isSignedOut, let chat = conversation(for: chatID) else { return }
        if !activeSection.includes(chat) { activeSection = chat.section }
        canLoadPhotos = !isDemoService
        if selectedChatID != chatID { lastErrorMessage = nil }
        selectedChatID = chatID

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
        if markRead(chatID) { onRead([chatID]) }
    }

    @discardableResult
    private func markRead(_ chatID: ChatID) -> Bool {
        guard let index = conversationIndexByChatID[chatID] else { return false }
        if let latestID = messagesByChat[chatID]?.last?.messageID,
           conversations[index].lastReadMessageID != latestID {
            conversations[index].lastReadMessageID = latestID
        }
        let hadUnread = conversations[index].unreadCount != 0
        if hadUnread {
            conversations[index].readThrough = conversations[index].lastActivityAt.timeIntervalSince1970
            conversations[index].unreadCount = 0
        }
        if (unseenBelowCountByChat[chatID] ?? 0) != 0 {
            unseenBelowCountByChat[chatID] = 0
        }
        return hadUnread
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
        let command = SendReplyCommand(destination: destination, body: currentDraft.text, mentions: currentDraft.mentions ?? [])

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
                    if self.isConversationFocused(destination.conversationKey), self.markRead(destination.chatID) {
                        self.onRead([destination.chatID])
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
        guard canSend(in: chatID), !emoji.isEmpty,
              let message = messagesByChat[chatID]?.first(where: { $0.messageID == messageID }) else { return nil }

        var reactor = ReactionReactor(userID: profile.userID, displayName: profile.userDisplayName)
        reactor.nativeKey = message.reactions.first { $0.emoji == emoji }?.nativeKey(for: profile.userID)
        applyLocalReactionMutation(
            chatID: chatID, messageID: messageID, emoji: emoji, reactor: reactor,
            isAdded: !message.hasReaction(emoji, from: reactor.userID)
        )

        // Repeat clicks change the desired state. Only one request per emoji may be in flight.
        if let id = pendingReactions[message.key]?[emoji] { return activeTasks[id] }
        let id = UUID()
        pendingReactions[message.key, default: [:]][emoji] = id
        let destination = Destination(
            accountID: accountID, sessionGeneration: sessionGeneration, chatID: chatID,
            threadRootMessageID: message.parentMessageID, targetMessageID: messageID
        )
        lastErrorMessage = nil
        let task = Task<Bool, Never> { [weak self] in
            guard let self else { return false }
            defer {
                self.pendingReactions[message.key]?[emoji] = nil
                if self.pendingReactions[message.key]?.isEmpty == true { self.pendingReactions[message.key] = nil }
                self.activeTasks[id] = nil
            }
            var confirmed = message
            do {
                while !self.isSignedOut, self.sessionGeneration == destination.sessionGeneration,
                      let current = self.messagesByChat[chatID]?.first(where: { $0.key == message.key }) {
                    let desired = current.hasReaction(emoji, from: reactor.userID)
                    if desired == confirmed.hasReaction(emoji, from: reactor.userID) {
                        self.persistCacheIfConfigured()
                        return true
                    }
                    let updated = try await self.service.toggleReaction(ToggleReactionCommand(
                        destination: destination, messageID: messageID, emoji: emoji,
                        reactor: reactor, snapshot: confirmed
                    ))
                    guard updated.key == message.key, updated.hasReaction(emoji, from: reactor.userID) == desired else {
                        throw ChatServiceError.sendFailed("Could not update the reaction.")
                    }
                    confirmed = updated
                }
                return false
            } catch {
                guard !self.isSignedOut, self.sessionGeneration == destination.sessionGeneration else { return false }
                self.applyLocalReactionMutation(
                    chatID: chatID, messageID: messageID, emoji: emoji, reactor: reactor,
                    isAdded: confirmed.hasReaction(emoji, from: reactor.userID)
                )
                self.persistCacheIfConfigured()
                if !(error is CancellationError) { self.lastErrorMessage = error.localizedDescription }
                return false
            }
        }
        activeTasks[id] = task
        return task
    }

    public func reconnect() async {
        guard !isSignedOut else { return }
        let targetGeneration = sessionGeneration
        startEventStreamIfNeeded(generation: targetGeneration)

        do {
            let refreshed = try await service.listConversations(
                accountID: accountID,
                sessionGeneration: targetGeneration
            )
            guard !isSignedOut, sessionGeneration == targetGeneration else { return }

            // Native refresh does not include Graph-only channels.
            let cachedChannels = service.supportsChannels ? conversations.filter {
                GraphChatService.isChannel($0.chatID)
            } : []
            setConversations(refreshed.map { conversation in
                guard let existing = self.conversation(for: conversation.chatID) else { return conversation }
                var updated = conversation
                if conversation.kind == .channel {
                    if conversation.title == "Channel" { updated.title = existing.title }
                    updated.subtitle = conversation.subtitle ?? existing.subtitle
                    updated.teamID = conversation.teamID ?? existing.teamID
                }
                if conversation.usesSenderNames == true && existing.usesSenderNames == true {
                    updated.title = existing.title
                }
                if !isDemoService && conversation.lastActivityAt > existing.lastActivityAt {
                    hasMoreMessagesByChat[conversation.chatID] = nil
                }
                if isDemoService {
                    updated.unreadCount = existing.unreadCount
                } else if let readThrough = existing.readThrough, conversation.lastActivityAt.timeIntervalSince1970 <= readThrough {
                    updated.readThrough = readThrough
                    updated.unreadCount = 0
                } else if existing.unreadCount == 0, existing.lastReadMessageID != nil,
                          conversation.lastActivityAt <= existing.lastActivityAt {
                    updated.unreadCount = 0
                }
                updated.lastReadMessageID = existing.lastReadMessageID
                if conversation.peerID == existing.peerID, conversation.title == "Direct Chat",
                   existing.title != profile.userDisplayName { updated.title = existing.title }
                return updated
            } + cachedChannels)
            if activeSection == .chat, selectedConversation == nil { selectedChatID = initialChatID }
            connectionState = .connected
            canLoadPhotos = !isDemoService
            lastErrorMessage = nil
            isLoaded = true
        } catch {
            handleLoadError(error, generation: targetGeneration)
        }
    }

    public func signOut() {
        sessionGeneration = sessionGeneration.next()
        isSignedOut = true
        connectionState = .signedOut

        draftSave?.cancel()
        draftSave = nil
        eventStreamTask?.cancel()
        eventStreamTask = nil
        for task in activeTasks.values {
            task.cancel()
        }
        activeTasks.removeAll()
        canLoadPhotos = false
        presenceExpiry?.cancel()
        presenceByUser.removeAll()
        keepGreenTask?.cancel()
        keepGreenTask = nil
        isUpdatingKeepGreen = false
        keepGreenEnabled = false
        keepGreenError = nil
        demoPreference = nil
        isSettingStatus = false
        statusError = nil
        presenceError = nil
        presenceReader = nil
        for photo in photos.values { photo.cancel() }
        photos.removeAll()
        rosters.removeAll()

        conversations.removeAll()
        conversationIndexByChatID.removeAll()
        messagesByChat.removeAll()
        timelineCacheByChat.removeAll()
        selectedChatID = nil
        lastViewed.removeAll()
        favoriteChatIDs.removeAll()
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
        loadedCalendarRange = nil
        mailFolders.removeAll()
        mailByFolder.removeAll()
        selectedMailID = nil
        mailSearchQuery = ""
        mailLoaded = false
        mailNextPage.removeAll()
        loadingFolders.removeAll()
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
                        if markRead(chatID) { onRead([chatID]) }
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

    private var initialChatID: ChatID? {
        conversations.first { $0.kind != .channel && !$0.isMeeting }?.chatID ?? conversations.first?.chatID
    }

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
        guard eventStreamTask == nil, let demo = service as? DemoChatService else { return }
        let stream = demo.events(accountID: accountID, sessionGeneration: generation)
        eventStreamTask = Task { [weak self] in
            for await event in stream {
                guard let self, !Task.isCancelled else { break }
                self.handleEvent(event)
            }
        }
    }

    @discardableResult
    private func fetchMessages(for destination: Destination) async -> Bool {
        guard loadingChats.insert(destination.chatID).inserted else { return false }
        defer { loadingChats.remove(destination.chatID) }
        do {
            try await loadPage(for: destination)
            markFocusedConversationReadIfVisible()
            if !isRefreshing { persistCacheIfConfigured() }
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
        for var message in incoming where message.key.conversationKey == key {
            if let index = indices[message.messageID] {
                if let pending = pendingReactions[message.key] {
                    for emoji in pending.keys {
                        let mine = messages[index].reactions.first { $0.emoji == emoji }?
                            .reactors.first { $0.userID == profile.userID }
                        let reactor = mine ?? ReactionReactor(userID: profile.userID, displayName: profile.userDisplayName)
                        message.setReaction(emoji, from: reactor, isAdded: mine != nil)
                    }
                }
                guard messages[index] != message else { continue }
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
        if let index = conversationIndexByChatID[chatID], conversations[index].usesSenderNames == true {
            let senders = messages.lazy.filter { !$0.isFromCurrentUser && $0.senderName != "Unknown" }
            let names = Set(senders.map(\.senderName)).sorted()
            if names.count > 1 { conversations[index].title = Conversation.groupTitle(names) }
        }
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

    private func applyLocalReactionMutation(
        chatID: ChatID,
        messageID: MessageID,
        emoji: String,
        reactor: ReactionReactor,
        isAdded: Bool
    ) {
        guard let index = messagesByChat[chatID]?.firstIndex(where: { $0.messageID == messageID }),
              var message = messagesByChat[chatID]?[index],
              message.hasReaction(emoji, from: reactor.userID) != isAdded else { return }
        message.setReaction(emoji, from: reactor, isAdded: isAdded)
        messagesByChat[chatID]?[index] = message
        timelineCacheByChat[chatID]?.updateReactions(from: message)
        timelineRevision &+= 1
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
        favoriteChatIDs = snapshot.favoriteChatIDs
        setConversations(snapshot.conversations)
        for (chatID, messages) in snapshot.messagesByChat {
            mergeLoadedMessages(messages, into: chatID)
        }
        for (chatID, draft) in snapshot.draftsByChat where draftsByChat[chatID] == nil {
            draftsByChat[chatID] = draft
        }
        if selectedChatID == nil {
            selectedChatID = initialChatID
        }
        if calendarEvents.isEmpty && !snapshot.calendarEvents.isEmpty {
            calendarEvents = snapshot.calendarEvents
            selectVisibleCalendarEvent()
        }
        if mailFolders.isEmpty && !snapshot.mailFolders.isEmpty {
            mailFolders = snapshot.mailFolders
            mailByFolder = snapshot.mailByFolder
            if selectedMailFolder == nil {
                selectedMailFolderID = mailFolders.first(where: { $0.kind == .inbox })?.id ?? mailFolders[0].id
            }
            selectedMailID = selectedMailID ?? mailByFolder[selectedMailFolderID]?.first?.messageID
        }
    }

    func persistCacheIfConfigured() {
        draftSave?.cancel()
        draftSave = nil
        guard let cacheStore, !isSignedOut else { return }
        let snapshot = CachedWorkspaceSnapshot(
            accountID: accountID,
            sessionGeneration: sessionGeneration,
            savedAt: Date(),
            conversations: conversations,
            messagesByChat: messagesByChat,
            draftsByChat: draftsByChat,
            favoriteChatIDs: favoriteChatIDs,
            calendarEvents: calendarEvents,
            mailFolders: mailFolders,
            mailByFolder: mailByFolder
        )
        try? cacheStore.save(snapshot)
    }
}
