import Foundation
import Observation

@MainActor
@Observable
public final class AppCoordinator {
    public private(set) var accountOrder: [AccountID] = []
    public private(set) var workspaces: [AccountID: AccountWorkspace] = [:]
    public private(set) var selectedAccountID: AccountID?
    public private(set) var alerts: [InAppAlert] = []
    public var isWindowActive: Bool = true
    public var isQuickSwitcherPresented: Bool = false
    public var isMessageSearchPresented: Bool = false
    public var messageSearchScope: MessageSearchScope = .currentWorkspace
    public var isConnectAccountPresented: Bool = false
    public var highlightedMessageKey: MessageKey?
    public private(set) var scrollTargetMessageKey: MessageKey?
    public private(set) var scrollTargetToken: UUID = UUID()

    @ObservationIgnored public let credentialStore: (any CredentialStore)?
    @ObservationIgnored public let cacheStore: (any AccountCacheStore)?
    @ObservationIgnored public let accountRegistry: (any AccountRegistryStore)?
    @ObservationIgnored private var notificationDeliverer: (any NotificationDelivering)?
    @ObservationIgnored private var lastGenerationByAccountID: [AccountID: SessionGeneration] = [:]
    @ObservationIgnored private var demoServices: [AccountID: DemoChatService] = [:]

    public init(
        credentialStore: (any CredentialStore)? = nil,
        cacheStore: (any AccountCacheStore)? = nil,
        accountRegistry: (any AccountRegistryStore)? = nil,
        notificationDeliverer: (any NotificationDelivering)? = nil
    ) {
        self.credentialStore = credentialStore
        self.cacheStore = cacheStore
        self.accountRegistry = accountRegistry
        self.notificationDeliverer = notificationDeliverer
    }

    public func setNotificationDeliverer(_ deliverer: (any NotificationDelivering)?) {
        self.notificationDeliverer = deliverer
    }

    public var orderedWorkspaces: [AccountWorkspace] {
        accountOrder.compactMap { workspaces[$0] }
    }

    public var selectedWorkspace: AccountWorkspace? {
        guard let selectedAccountID else { return nil }
        return workspaces[selectedAccountID]
    }

    public var totalUnreadCount: Int {
        orderedWorkspaces.reduce(0) { $0 + $1.totalUnreadCount }
    }

    // MARK: - Account Management

    @discardableResult
    public func addAccount(
        profile: AccountProfile,
        service: any ChatService,
        selectIfFirst: Bool = true,
        useCache: Bool = true
    ) -> AccountWorkspace {
        let nextGeneration = lastGenerationByAccountID[profile.id]?.next() ?? SessionGeneration()
        lastGenerationByAccountID[profile.id] = nextGeneration

        let workspace = AccountWorkspace(
            profile: profile,
            sessionGeneration: nextGeneration,
            service: service,
            cacheStore: useCache ? cacheStore : nil,
            isConversationFocused: { [weak self] key in
                guard let self else { return false }
                guard self.isWindowActive else { return false }
                guard self.selectedAccountID == key.accountID else { return false }
                return self.selectedWorkspace?.activeSection.isChat == true && self.selectedWorkspace?.selectedChatID == key.chatID
            },
            onAlert: { [weak self] alert in
                guard let self else { return }
                guard !self.alerts.contains(where: { $0.messageKey == alert.messageKey }) else { return }
                self.alerts.insert(alert, at: 0)
                self.notificationDeliverer?.post(alert: alert)
            },
            onRead: { [weak self] chats in
                self?.alerts.removeAll {
                    $0.destination.accountID == profile.id &&
                    $0.destination.sessionGeneration == nextGeneration &&
                    chats.contains($0.destination.chatID)
                }
            }
        )

        workspaces[profile.id]?.signOut()
        workspaces[profile.id] = workspace
        if !accountOrder.contains(profile.id) {
            accountOrder.append(profile.id)
        }
        demoServices[profile.id] = service as? DemoChatService
        if selectIfFirst && selectedAccountID == nil {
            selectedAccountID = profile.id
        }
        return workspace
    }

    public func isDemoAccount(_ accountID: AccountID) -> Bool {
        demoServices[accountID] != nil
    }

    @discardableResult
    public func connectGraphAccount(
        profile: AccountProfile,
        configuration: GraphClientConfiguration,
        credentials: StoredAccountCredentials,
        transport: any HTTPTransport = URLSessionHTTPTransport(),
        oauthClient: EntraOAuthClient = EntraOAuthClient()
    ) throws -> AccountWorkspace {
        guard credentials.accountID == profile.id, credentials.userID == profile.userID,
              credentials.tenantID == profile.tenantID else {
            throw ChatServiceError.unavailable("The sign-in does not match this workspace.")
        }
        let store: any CredentialStore = credentialStore ?? InMemoryCredentialStore()
        try store.save(credentials)

        let record = PersistedAccountRecord(profile: profile, configuration: configuration)
        try accountRegistry?.upsert(record)
        let workspace = addGraphAccount(record, store: store, transport: transport, oauthClient: oauthClient)
        selectAccount(workspace.accountID)
        return workspace
    }

    @discardableResult
    public func restorePersistedAccounts(
        transport: any HTTPTransport = URLSessionHTTPTransport(),
        oauthClient: EntraOAuthClient = EntraOAuthClient()
    ) -> [AccountWorkspace] {
        guard let accountRegistry,
              let store = credentialStore,
              let records = try? accountRegistry.loadAll()
        else {
            return []
        }

        var restored: [AccountWorkspace] = []
        for record in records {
            guard workspaces[record.id] == nil else { continue }
            guard let credentials = try? store.load(for: record.id),
                  credentials.accountID == record.id, credentials.userID == record.profile.userID,
                  credentials.tenantID == record.profile.tenantID else { continue }

            let workspace = addGraphAccount(record, store: store, transport: transport, oauthClient: oauthClient)
            workspace.hydrateFromCacheOnly()
            restored.append(workspace)
        }
        return restored
    }

    private func addGraphAccount(
        _ record: PersistedAccountRecord,
        store: any CredentialStore,
        transport: any HTTPTransport,
        oauthClient: EntraOAuthClient
    ) -> AccountWorkspace {
        let config = record.configuration
        let provider = RefreshingGraphTokenProvider(
            store: store,
            configuration: EntraOAuthConfiguration(
                clientID: config.clientID,
                tenantID: config.tenantID,
                scopes: config.scopes,
                graphBaseURL: config.baseURL
            ),
            oauthClient: oauthClient
        )
        let native = config.usesNativeTeamsChat ? TeamsNativeChatService(
            profile: record.profile, configuration: config, tokenProvider: provider, transport: transport
        ) : nil
        if let native, !config.includeCalendar && !config.includeMail && !config.includeChannels && !config.allowSend {
            return addAccount(profile: record.profile, service: native, selectIfFirst: false)
        }
        let graphProvider: any GraphTokenProvider = native == nil ? provider : SupplementalGraphTokenProvider(session: provider)
        let service = GraphChatService(
            profile: record.profile, configuration: config, tokenProvider: graphProvider,
            nativeChat: native, transport: transport
        )
        return addAccount(profile: record.profile, service: service, selectIfFirst: false)
    }

    public func loadAll() async {
        for workspace in orderedWorkspaces {
            await workspace.loadInitial()
        }
    }

    public func selectAccount(_ accountID: AccountID) {
        guard workspaces[accountID] != nil else { return }
        selectedAccountID = accountID
        selectedWorkspace?.markFocusedConversationReadIfVisible()
    }

    public func selectAccount(at index: Int) {
        guard accountOrder.indices.contains(index) else { return }
        selectAccount(accountOrder[index])
    }

    public func setWindowActive(_ active: Bool) {
        isWindowActive = active
        if active {
            selectedWorkspace?.markFocusedConversationReadIfVisible()
        }
    }

    @discardableResult
    public func openDestination(_ destination: Destination) -> Bool {
        guard let workspace = workspaces[destination.accountID],
              !workspace.isSignedOut,
              workspace.sessionGeneration == destination.sessionGeneration,
              workspace.conversation(for: destination.chatID) != nil
        else {
            return false
        }

        selectedAccountID = destination.accountID
        workspace.selectConversation(destination.chatID)
        if let targetMessageID = destination.targetMessageID {
            let key = MessageKey(
                accountID: destination.accountID,
                chatID: destination.chatID,
                messageID: targetMessageID
            )
            scrollTargetMessageKey = key
            highlightedMessageKey = key
            scrollTargetToken = UUID()
        }
        return true
    }

    @discardableResult
    public func openMail(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        folderID: MailFolderID,
        messageID: MailMessageID
    ) -> Bool {
        guard let workspace = workspaces[accountID],
              !workspace.isSignedOut,
              workspace.sessionGeneration == sessionGeneration,
              workspace.mailMessages(in: folderID).contains(where: { $0.messageID == messageID })
        else { return false }

        selectedAccountID = accountID
        workspace.activeSection = .mail
        workspace.mailFilter = .all
        workspace.mailSearchQuery = ""
        workspace.selectMailFolder(folderID)
        workspace.selectMail(messageID)
        return true
    }

    @discardableResult
    public func openCalendarEvent(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        eventID: CalendarEventID
    ) -> Bool {
        guard let workspace = workspaces[accountID],
              !workspace.isSignedOut,
              workspace.sessionGeneration == sessionGeneration,
              let event = workspace.calendarEvents.first(where: { $0.eventID == eventID })
        else { return false }

        selectedAccountID = accountID
        workspace.activeSection = .calendar
        workspace.calendarFocusDate = event.start
        workspace.selectCalendarEvent(eventID)
        return true
    }

    @discardableResult
    public func handleNotificationPayload(_ userInfo: [AnyHashable: Any]) -> Bool {
        guard let destination = DestinationNotificationCodec.decode(from: userInfo) else {
            return false
        }
        return openDestination(destination)
    }

    @discardableResult
    public func openAlert(_ alert: InAppAlert) -> Bool {
        dismissAlert(alert.id)
        return openDestination(alert.destination)
    }

    public func dismissAlert(_ alertID: UUID) {
        alerts.removeAll { $0.id == alertID }
    }

    public func removeAccount(_ accountID: AccountID) {
        guard let workspace = workspaces.removeValue(forKey: accountID) else { return }
        lastGenerationByAccountID[accountID] = workspace.sessionGeneration
        workspace.signOut()
        accountOrder.removeAll { $0 == accountID }
        demoServices.removeValue(forKey: accountID)
        alerts.removeAll { $0.destination.accountID == accountID }

        try? credentialStore?.delete(for: accountID)
        try? accountRegistry?.delete(accountID: accountID)

        if highlightedMessageKey?.accountID == accountID {
            highlightedMessageKey = nil
        }
        if scrollTargetMessageKey?.accountID == accountID {
            scrollTargetMessageKey = nil
        }

        if selectedAccountID == accountID {
            selectedAccountID = accountOrder.first
            selectedWorkspace?.markFocusedConversationReadIfVisible()
        }
    }

    // MARK: - Unread Navigation

    @discardableResult
    public func navigateToUnread(
        direction: UnreadNavigationDirection = .next,
        crossAccount: Bool = true
    ) -> Destination? {
        guard !accountOrder.isEmpty else { return nil }

        if let current = selectedWorkspace,
           let nextChat = current.nextUnreadChatID(from: current.selectedChatID, direction: direction)
        {
            let destination = Destination(
                accountID: current.accountID,
                sessionGeneration: current.sessionGeneration,
                chatID: nextChat
            )
            return openDestination(destination) ? destination : nil
        }

        guard crossAccount, accountOrder.count > 1 else { return nil }
        let currentIndex = selectedAccountID.flatMap { accountOrder.firstIndex(of: $0) } ?? 0
        let step = direction == .next ? 1 : -1

        for offset in 1..<accountOrder.count {
            let idx = (currentIndex + offset * step + accountOrder.count) % accountOrder.count
            let candidateID = accountOrder[idx]
            guard let workspace = workspaces[candidateID],
                  let unreadChat = workspace.nextUnreadChatID(from: nil, direction: direction)
            else {
                continue
            }
            let destination = Destination(
                accountID: workspace.accountID,
                sessionGeneration: workspace.sessionGeneration,
                chatID: unreadChat
            )
            if openDestination(destination) {
                return destination
            }
        }
        return nil
    }

    // MARK: - Local search

    private func searchWorkspaces(_ scope: MessageSearchScope) -> [AccountWorkspace] {
        if scope == .currentChat { return [] }
        if scope == .allWorkspaces { return orderedWorkspaces.filter { !$0.isSignedOut } }
        guard let selectedWorkspace, !selectedWorkspace.isSignedOut else { return [] }
        return [selectedWorkspace]
    }

    public func searchMessages(
        matching query: String,
        scope: MessageSearchScope = .currentWorkspace,
        limit: Int = 60
    ) -> [MessageSearchResult] {
        guard limit > 0 else { return [] }
        if scope == .currentChat {
            guard let workspace = selectedWorkspace, workspace.activeSection.isChat,
                  let chat = workspace.selectedConversation else { return [] }
            return workspace.searchMessages(matching: query, in: chat.chatID, limit: limit)
        }
        if scope == .currentWorkspace { return selectedWorkspace?.searchMessages(matching: query, limit: limit) ?? [] }
        let matches = orderedWorkspaces.flatMap { $0.searchMessages(matching: query, limit: limit) }
        return Array(matches.sorted(by: MessageSearchResult.newestFirst).prefix(limit))
    }

    public func searchMail(
        matching query: String,
        scope: MessageSearchScope = .currentWorkspace,
        limit: Int = 60
    ) -> [MailSearchResult] {
        guard limit > 0 else { return [] }
        if scope == .currentChat { return [] }
        if scope == .currentWorkspace { return selectedWorkspace?.searchMail(matching: query, limit: limit) ?? [] }
        let matches = orderedWorkspaces.flatMap { $0.searchMail(matching: query, limit: limit) }
        return Array(matches.sorted(by: MailSearchResult.newestFirst).prefix(limit))
    }

    public func searchCalendar(
        matching query: String, scope: MessageSearchScope = .currentWorkspace
    ) -> [(event: CalendarEvent, sessionGeneration: SessionGeneration)] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        return searchWorkspaces(scope).flatMap { workspace in
            workspace.calendarEvents.filter { event in
                [event.subject, event.organizerName, event.organizerEmail ?? "", event.location ?? "", event.bodyPreview]
                    .contains { $0.localizedStandardContains(term) } ||
                event.attendees.contains { $0.name.localizedStandardContains(term) || $0.email.localizedStandardContains(term) }
            }.map { ($0, workspace.sessionGeneration) }
        }
    }

    public func quickSwitchResults(
        matching query: String, scope: MessageSearchScope = .currentWorkspace
    ) -> [QuickSwitchItem] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var matches: [(rank: Int, item: QuickSwitchItem)] = []
        for workspace in searchWorkspaces(scope) {
            for chat in workspace.conversations {
                let title = chat.title.lowercased()
                let preview = workspace.preview(for: chat)
                var detail = chat.kind == .channel ? chat.subtitle ?? preview : preview ?? chat.subtitle
                let rank: Int
                if term.isEmpty || title.hasPrefix(term) || title.hasPrefix("#\(term)") {
                    rank = 0
                } else if title.localizedStandardContains(term) {
                    rank = 1
                } else if chat.subtitle?.localizedStandardContains(term) == true {
                    detail = chat.subtitle
                    rank = 2
                } else if let person = (chat.participants + (chat.callRecipients ?? [])).first(where: { $0.localizedStandardContains(term) }) {
                    detail = person
                    rank = 2
                } else if preview?.localizedStandardContains(term) == true {
                    detail = preview
                    rank = 3
                } else {
                    continue
                }

                let destination = Destination(
                    accountID: workspace.accountID, sessionGeneration: workspace.sessionGeneration, chatID: chat.chatID
                )
                matches.append((rank, QuickSwitchItem(
                    id: chat.key, destination: destination, kind: chat.kind, title: chat.title, subtitle: detail,
                    unreadCount: chat.unreadCount, hasDraft: !workspace.draft(for: chat.chatID).isEmpty,
                    accountName: workspace.profile.displayName
                )))
            }
        }

        return matches.sorted { $0.rank < $1.rank }.map(\.item)
    }

    // MARK: - Meeting Handoff

    public func meetingHandoffRequest(
        for url: URL,
        in conversation: Conversation,
        workspace: AccountWorkspace
    ) -> MeetingHandoffRequest? {
        meetingHandoffRequest(for: url, title: conversation.title, workspace: workspace)
    }

    public func meetingHandoffRequest(
        for url: URL,
        title: String,
        workspace: AccountWorkspace
    ) -> MeetingHandoffRequest? {
        guard MeetingHandoff.isPermittedMeetingURL(url) else { return nil }
        return MeetingHandoffRequest(
            url: url,
            accountID: workspace.accountID,
            accountDisplayName: workspace.profile.displayName,
            userDisplayName: workspace.profile.userDisplayName,
            tenantName: workspace.profile.tenantName,
            chatTitle: title
        )
    }

    // MARK: - Demo Helpers

    public static func makeDemoCoordinator(
        sameTenant: Bool = false,
        credentialStore: (any CredentialStore)? = nil,
        cacheStore: (any AccountCacheStore)? = nil,
        notificationDeliverer: (any NotificationDelivering)? = nil
    ) -> (coordinator: AppCoordinator, services: [AccountID: DemoChatService]) {
        let pair = DemoFixtures.makeDemoPair(sameTenant: sameTenant)
        return makeCoordinator(
            from: [pair.cedar, pair.harbor],
            credentialStore: credentialStore,
            cacheStore: cacheStore,
            notificationDeliverer: notificationDeliverer
        )
    }

    public static func makeCoordinator(
        from seeds: [AccountSeed],
        credentialStore: (any CredentialStore)? = nil,
        cacheStore: (any AccountCacheStore)? = nil,
        notificationDeliverer: (any NotificationDelivering)? = nil
    ) -> (coordinator: AppCoordinator, services: [AccountID: DemoChatService]) {
        let coordinator = AppCoordinator(
            credentialStore: credentialStore,
            cacheStore: cacheStore,
            notificationDeliverer: notificationDeliverer
        )
        for seed in seeds {
            let service = DemoChatService(seed: seed)
            coordinator.addAccount(profile: seed.profile, service: service)
        }
        return (coordinator, coordinator.demoServices)
    }

    public func injectDemoMessageIntoOtherAccount() async {
        guard let targetID = accountOrder.first(where: { $0 != selectedAccountID }) ?? selectedAccountID,
              let workspace = workspaces[targetID],
              let service = demoServices[targetID]
        else {
            return
        }
        let targetChat = workspace.conversation(for: ChatID("general")) != nil
            ? ChatID("general")
            : (workspace.conversations.first?.chatID ?? ChatID("general"))
        await service.emitSyntheticIncomingMessage(
            chatID: targetChat,
            sessionGeneration: workspace.sessionGeneration
        )
    }

    public func failNextSendOnceInSelectedAccount() async {
        guard let selectedAccountID, let service = demoServices[selectedAccountID] else { return }
        await service.setFailNextSendOnce(reason: "Simulated offline delivery failure — your draft was preserved.")
    }

    public func reconnectAccount(_ accountID: AccountID) async {
        if demoServices[accountID] != nil {
            await toggleAvailability(for: accountID)
        } else if let workspace = workspaces[accountID] {
            await workspace.refresh()
        }
    }

    public func toggleAvailability(for accountID: AccountID) async {
        guard let workspace = workspaces[accountID],
              let service = demoServices[accountID]
        else {
            return
        }
        let currentlyUnavailable = await service.currentUnavailableState()
        if currentlyUnavailable {
            await service.setUnavailable(false, sessionGeneration: workspace.sessionGeneration)
            await workspace.reconnect()
        } else {
            await service.setUnavailable(
                true,
                reason: "\(workspace.profile.displayName) is temporarily offline.",
                sessionGeneration: workspace.sessionGeneration
            )
        }
    }
}
