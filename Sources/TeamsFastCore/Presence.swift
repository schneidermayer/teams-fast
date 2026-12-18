import Foundation

public enum UserPresence: String, Sendable {
    case available = "Available"
    case busy = "Busy"
    case doNotDisturb = "Do not disturb"
    case away = "Away"
    case beRightBack = "Be right back"
    case offline = "Offline"
    case unknown = "Status unknown"

    public static let selectable: [Self] = [.available, .busy, .doNotDisturb, .beRightBack, .away, .offline]

    public var title: String { rawValue }

    init(availability: String?) {
        switch availability?.lowercased() {
        case "available": self = .available
        case "busy", "inacall", "inameeting": self = .busy
        case "donotdisturb", "presenting", "focusing": self = .doNotDisturb
        case "away", "availableidle", "busyidle": self = .away
        case "berightback": self = .beRightBack
        case "offline": self = .offline
        default: self = .unknown
        }
    }
}

extension AccountWorkspace {
    public var ownPresence: UserPresence { presence(for: profile.userID) }

    public var canKeepGreen: Bool {
        guard !isSignedOut, connectionState.isConnected || keepGreenEnabled else { return false }
        if let demo = service as? DemoChatService { return demo.profile.id == accountID }
        guard let graph = service as? GraphChatService else { return false }
        return graph.profile == profile && graph.configuration.canKeepGreen
    }

    public var canSetStatus: Bool { connectionState.isConnected && canKeepGreen }

    public func setStatus(_ status: UserPresence?) async {
        guard canSetStatus, !isSettingStatus, status != .unknown else { return }
        if let demo = service as? DemoChatService {
            demoPreference = status
            updateDemoPresence(demo)
            return
        }
        guard let graph = service as? GraphChatService else { return }
        let generation = sessionGeneration
        isSettingStatus = true
        statusError = nil
        defer { isSettingStatus = false }
        do {
            try await graph.setPreferredPresence(status, accountID: accountID)
            guard !isSignedOut, generation == sessionGeneration else { return }
            await reloadOwnPresence()
        } catch {
            guard !isSignedOut, generation == sessionGeneration else { return }
            statusError = "Could not update status. \(error.localizedDescription)"
        }
    }

    private func updateDemoPresence(_ demo: DemoChatService) {
        presenceByUser[profile.userID] = demoPreference ?? (keepGreenEnabled ? .available : demo.presence[profile.userID])
    }

    public func setKeepGreen(_ enabled: Bool) async {
        guard canKeepGreen, !isUpdatingKeepGreen, enabled != keepGreenEnabled else { return }
        if let demo = service as? DemoChatService {
            keepGreenEnabled = enabled
            updateDemoPresence(demo)
            return
        }
        keepGreenTask?.cancel()
        isUpdatingKeepGreen = true
        keepGreenError = nil
        let task = Task { await self.updateKeepGreen(enabled) }
        keepGreenTask = task
        await task.value
        guard !isSignedOut, keepGreenError == nil else { return }
        await reloadOwnPresence()
    }

    private func reloadOwnPresence() async {
        presenceRevision += 1
        if canMonitorPresence && nextPresenceRefresh <= .now + .seconds(60) {
            nextPresenceRefresh = .now
            await refreshPresence()
        } else {
            presenceByUser[UserID(profile.userID.rawValue.lowercased())] = nil
        }
    }

    private func updateKeepGreen(_ enabled: Bool) async {
        guard !Task.isCancelled else { return }
        defer { isUpdatingKeepGreen = false }
        guard canKeepGreen, let graph = service as? GraphChatService else { return }
        let generation = sessionGeneration
        isUpdatingKeepGreen = true
        do {
            try await graph.setKeepGreen(enabled, accountID: accountID)
            guard !Task.isCancelled, !isSignedOut, generation == sessionGeneration else { return }
            keepGreenEnabled = enabled
            if enabled {
                scheduleKeepGreenRenewal(after: .seconds(210))
            } else {
                keepGreenTask = nil
            }
        } catch {
            guard !Task.isCancelled, !isSignedOut, generation == sessionGeneration else { return }
            let reason = keepGreenEnabled
                ? "Keep green stopped. The previous session expires within five minutes."
                : "Could not start Keep green."
            keepGreenTask = nil
            keepGreenEnabled = false
            keepGreenError = "\(reason) \(error.localizedDescription)"
        }
    }

    func scheduleKeepGreenRenewal(after delay: Duration) {
        let generation = sessionGeneration
        keepGreenTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, self.keepGreenEnabled, generation == self.sessionGeneration else { return }
            await self.updateKeepGreen(true)
        }
    }

    public func presence(for conversation: Conversation) -> UserPresence {
        guard conversation.key.accountID == accountID, conversation.kind == .direct,
              let peer = conversation.peerID else { return .unknown }
        return presence(for: peer)
    }

    public func presence(for userID: UserID) -> UserPresence {
        guard connectionState.isConnected else { return .unknown }
        return presenceByUser[UserID(userID.rawValue.lowercased())] ?? .unknown
    }

    private var presenceService: GraphChatService? { presenceReader ?? (service as? GraphChatService) }

    public var presenceMonitorID: ObjectIdentifier? { presenceService.map(ObjectIdentifier.init) }

    public func connectPresence(
        clientID: String,
        transport: any HTTPTransport = URLSessionHTTPTransport(),
        authenticate: @MainActor (URL) async throws -> URL
    ) async throws {
        guard isWorkAccount else { throw CancellationError() }
        guard UUID(uuidString: clientID) != nil,
              clientID.lowercased() != EntraOAuthConfiguration.microsoftTeamsClientID else {
            throw EntraOAuthError.invalidConfiguration("Enter an approved Entra desktop app ID.")
        }
        let generation = sessionGeneration
        let config = EntraOAuthConfiguration(
            clientID: clientID, tenantID: profile.tenantID.rawValue,
            redirectURI: EntraOAuthConfiguration.teamsFastRedirectURI,
            scopes: ["offline_access", "User.Read", "Presence.Read.All"]
        )
        let oauth = EntraOAuthClient(transport: transport)
        let pkce = try PKCEChallenge.generate()
        let url = try oauth.authorizationURL(configuration: config, pkce: pkce, loginHint: profile.userEmail)
        let callback = try await authenticate(url)
        let code = try oauth.parseCallbackURL(callback, expectedState: pkce.state, redirectURI: config.redirectURI)
        let token = try await oauth.exchangeCode(code, pkce: pkce, configuration: config)
        let identity = try await oauth.fetchAccountProfile(
            accountID: accountID, accessToken: token.accessToken, configuration: config,
            workspaceLabel: profile.displayName, badgeTone: profile.badgeTone
        )
        guard generation == sessionGeneration, !isSignedOut else { throw CancellationError() }
        guard identity.userID.rawValue.lowercased() == profile.userID.rawValue.lowercased(),
              identity.tenantID.rawValue.lowercased() == profile.tenantID.rawValue.lowercased() else {
            throw ChatServiceError.unavailable("Sign in with the same work account and organization.")
        }
        let store = InMemoryCredentialStore()
        try store.save(oauth.makeCredentials(accountID: accountID, tenantID: profile.tenantID,
                                             userID: profile.userID, tokenResponse: token, fallbackScopes: config.scopes))
        presenceReader = GraphChatService(
            profile: profile, configuration: config.graphConfiguration(for: profile, allowSend: false),
            tokenProvider: RefreshingGraphTokenProvider(store: store, configuration: config, oauthClient: oauth),
            transport: transport
        )
        presenceRevision += 1
        nextPresenceRefresh = .now
        presenceError = nil
    }

    public var canMonitorPresence: Bool {
        (isLoaded || canLoadPhotos || keepGreenEnabled || isSettingStatus || presenceReader != nil) && connectionState.isConnected &&
            presenceService?.configuration.canReadOwnPresence == true
    }

    public func monitorPresence() async {
        while canMonitorPresence && !Task.isCancelled {
            await refreshPresence()
            try? await Task.sleep(until: nextPresenceRefresh, tolerance: .seconds(5), clock: .continuous)
        }
    }

    func refreshPresence() async {
        guard canMonitorPresence, !Task.isCancelled, let graph = presenceService,
              ContinuousClock.now >= nextPresenceRefresh else { return }
        let generation = sessionGeneration
        let revision = presenceRevision
        nextPresenceRefresh = .now + .seconds(60)
        let peers = graph.configuration.canReadPresence
            ? conversations.compactMap { $0.kind == .direct ? $0.peerID : nil } : []
        var failure: String?
        let updated: [UserID: UserPresence]
        do {
            updated = try await graph.presence(accountID: accountID, userIDs: peers + [profile.userID])
        } catch {
            guard revision == presenceRevision else { return }
            updated = [:]
            failure = "Could not load online status. \(error.localizedDescription)"
            switch error {
            case ChatServiceError.rateLimited(let seconds):
                nextPresenceRefresh = .now + .seconds(max(seconds ?? 60, 60))
            case ChatServiceError.unavailable(let reason):
                if reason.contains("HTTP 403") {
                    failure = graph.configuration.usesNativeTeamsChat
                        ? "Microsoft denied online status (HTTP 403)."
                        : "Microsoft denied online status (HTTP 403). Use an approved Entra app with Presence.Read.All."
                }
                nextPresenceRefresh = .now + .seconds(900)
            default: break
            }
        }
        guard revision == presenceRevision, generation == sessionGeneration, !isSignedOut else { return }
        guard !Task.isCancelled, connectionState.isConnected else {
            nextPresenceRefresh = .now
            return
        }
        if presenceError != failure { presenceError = failure }
        if updated != presenceByUser { presenceByUser = updated }
        presenceExpiry?.cancel()
        if !updated.isEmpty {
            presenceExpiry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(120))
                if !Task.isCancelled { self?.presenceByUser.removeAll() }
            }
        }
    }
}
