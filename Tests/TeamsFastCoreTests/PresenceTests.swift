import Foundation
import Testing
import os
@testable import TeamsFastCore

@Suite("Teams presence")
struct PresenceTests {
    private let profile = AccountProfile(
        id: AccountID("work"), displayName: "Work", userDisplayName: "Me",
        userID: UserID("aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"),
        tenantID: TenantID("tenant"), tenantName: "Work", badgeTone: .pine
    )

    private func service(_ transport: MockHTTPTransport, enabled: Bool = true, writable: Bool = false) throws -> GraphChatService {
        let store = InMemoryCredentialStore()
        try store.save(StoredAccountCredentials(
            accountID: profile.id, tenantID: profile.tenantID, userID: profile.userID, accessToken: "presence"
        ))
        var scopes = EntraOAuthConfiguration.scopes(allowSend: false, includePresence: enabled)
        if writable { scopes.append("Presence.ReadWrite") }
        return GraphChatService(
            profile: profile, configuration: .init(clientID: "client", tenantID: "tenant", scopes: scopes, allowSend: writable),
            tokenProvider: CredentialStoreTokenProvider(store: store), transport: transport
        )
    }

    @Test("Demo statuses are local to each account and clear at sign-out")
    @MainActor
    func offline() async throws {
        let (app, _) = AppCoordinator.makeDemoCoordinator()
        await app.loadAll()
        let cedar = app.orderedWorkspaces[0], harbor = app.orderedWorkspaces[1]
        let elena = try #require(cedar.conversations(of: .direct).first)
        let sara = try #require(harbor.conversations(of: .direct).first)
        let group = try #require(cedar.conversations(of: .group).first)
        #expect(!cedar.canMonitorPresence)
        #expect(cedar.ownPresence == .available)
        #expect(cedar.presence(for: elena) == .available)
        #expect(cedar.presence(for: group) == .unknown)
        #expect(cedar.presence(for: sara) == .unknown)
        #expect(harbor.presence(for: sara) == .away)
        await harbor.setKeepGreen(true)
        #expect(harbor.keepGreenEnabled && harbor.ownPresence == .available)
        #expect(!cedar.keepGreenEnabled)
        #expect(harbor.presence(for: sara) == .away)
        for status in UserPresence.selectable {
            await harbor.setStatus(status)
            #expect(harbor.ownPresence == status)
            #expect(cedar.ownPresence == .available)
        }
        await harbor.setKeepGreen(false)
        #expect(harbor.ownPresence == .offline)
        await harbor.setStatus(nil)
        cedar.signOut()
        await cedar.setStatus(.busy)
        #expect(!cedar.canSetStatus)
        #expect(cedar.ownPresence == .unknown)
        #expect(harbor.ownPresence == .busy)
    }

    @Test("Preferred status uses the signed-in user and displays the effective Graph status")
    @MainActor
    func preferredPresence() async throws {
        let me = profile.userID.rawValue
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            let json = request.httpMethod == "GET" ? #"{"id":"\#(me)","availability":"Away"}"# : ""
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let graph = try service(transport, enabled: false, writable: true)
        let workspace = AppCoordinator().addAccount(profile: profile, service: graph)
        await #expect(throws: ChatServiceError.self) {
            try await graph.setPreferredPresence(.busy, accountID: AccountID("other"))
        }
        let readOnly = AppCoordinator().addAccount(profile: profile, service: try service(transport))
        await readOnly.setStatus(.available)
        await workspace.setStatus(.unknown)
        #expect(transport.recordedRequests().isEmpty)
        let names = ["Available", "Busy", "DoNotDisturb", "BeRightBack", "Away", "Offline"]
        #expect(UserPresence.selectable.count == names.count)
        for (status, name) in zip(UserPresence.selectable, names) {
            await workspace.setStatus(status)
            let request = try #require(transport.recordedRequests().last { $0.httpMethod == "POST" })
            #expect(request.url?.path == "/v1.0/users/\(me)/presence/setUserPreferredPresence")
            let body = try #require(request.httpBody)
            #expect(try JSONDecoder().decode([String: String].self, from: body) == [
                "availability": name, "activity": status == .offline ? "OffWork" : name, "expirationDuration": "PT1H"
            ])
            #expect(workspace.ownPresence == .away)
        }
        await workspace.setStatus(nil)
        let reset = try #require(transport.recordedRequests().last { $0.httpMethod == "POST" })
        #expect(reset.url?.path == "/v1.0/users/\(me)/presence/clearUserPreferredPresence")
        #expect(reset.httpBody == Data("{}".utf8))
        #expect(workspace.statusError == nil)
    }

    @Test("Keep green uses a short app session and leaves the user's preferred status intact")
    @MainActor
    func keepGreen() async throws {
        let me = profile.userID.rawValue
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            let status: Int
            var json = ""
            switch (request.httpMethod, url.path) {
            case ("POST", "/v1.0/users/\(me)/presence/setPresence"):
                let body = try #require(request.httpBody)
                #expect(try JSONDecoder().decode([String: String].self, from: body) == [
                    "sessionId": "client", "availability": "Available", "activity": "Available", "expirationDuration": "PT5M"
                ])
                status = 200
            case ("POST", "/v1.0/users/\(me)/presence/clearPresence"):
                let body = try #require(request.httpBody)
                #expect(try JSONDecoder().decode([String: String].self, from: body) == ["sessionId": "client"])
                status = 404
            case ("GET", "/v1.0/me/presence"):
                status = 200
                json = #"{"id":"\#(me)","availability":"DoNotDisturb"}"#
            default:
                Issue.record("Unexpected presence request \(url.path)")
                throw URLError(.badURL)
            }
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        let app = AppCoordinator()
        let graph = try service(transport, enabled: false, writable: true)
        await #expect(throws: ChatServiceError.self) {
            try await graph.setKeepGreen(true, accountID: AccountID("another-account"))
        }
        let readOnly = try service(transport)
        await #expect(throws: ChatServiceError.self) {
            try await readOnly.setKeepGreen(true, accountID: profile.id)
        }
        #expect(transport.recordedRequests().isEmpty)
        let workspace = app.addAccount(profile: profile, service: graph)
        #expect(workspace.canKeepGreen && !workspace.keepGreenEnabled)
        await workspace.setKeepGreen(true)
        await workspace.setKeepGreen(true)
        #expect(workspace.keepGreenEnabled && workspace.keepGreenError == nil)
        #expect(workspace.ownPresence == .doNotDisturb)
        let renewal = try #require(workspace.keepGreenTask)
        await workspace.setKeepGreen(false)
        #expect(renewal.isCancelled)
        #expect(!workspace.keepGreenEnabled && workspace.keepGreenError == nil)
        #expect(transport.recordedRequests().filter { $0.httpMethod == "POST" }.count == 2)
        await workspace.setKeepGreen(true)
        let pending = try #require(workspace.keepGreenTask)
        workspace.signOut()
        #expect(pending.isCancelled && !workspace.keepGreenEnabled && !workspace.canKeepGreen)
    }

    @Test("Keep green failures never fake an available badge or take chat offline")
    @MainActor
    func deniedKeepGreen() async throws {
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            return (Data(), HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: nil)!)
        }
        let workspace = AppCoordinator().addAccount(profile: profile, service: try service(transport, writable: true))
        await workspace.setKeepGreen(true)
        #expect(!workspace.keepGreenEnabled && !workspace.isUpdatingKeepGreen)
        #expect(workspace.keepGreenError?.contains("403") == true)
        #expect(workspace.ownPresence == .unknown)
        #expect(workspace.connectionState.isConnected)
        #expect(transport.recordedRequests().count == 1)
        await workspace.setStatus(.available)
        #expect(workspace.statusError?.contains("403") == true)
        #expect(workspace.ownPresence == .unknown)
        #expect(!workspace.isSettingStatus)
    }

    @Test("A failed background renewal stops the session and announces its expiry")
    @MainActor
    func renewal() async throws {
        let writes = OSAllocatedUnfairLock(initialState: 0)
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            let status = url.lastPathComponent == "setPresence" && writes.withLock({ count in
                count += 1
                return count == 1
            }) ? 200 : 403
            return (Data(), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        let app = AppCoordinator()
        let workspace = app.addAccount(profile: profile, service: try service(transport, writable: true))
        await workspace.setKeepGreen(true)
        #expect(workspace.keepGreenEnabled)
        app.setWindowActive(false)
        workspace.keepGreenTask?.cancel()
        workspace.scheduleKeepGreenRenewal(after: .zero)
        await workspace.keepGreenTask?.value
        #expect(writes.withLock { $0 } == 2)
        #expect(!workspace.keepGreenEnabled && workspace.keepGreenTask == nil)
        #expect(workspace.keepGreenError?.contains("expires") == true)
    }

    @Test("Graph checks permissions and account, deduplicates IDs and respects the 650-user limit")
    func batches() async throws {
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            #expect(url.path == "/v1.0/communications/getPresencesByUserId")
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer presence")
            return (Data(#"{"value":[]}"#.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let ids = (0...650).map { _ in UserID(UUID().uuidString) }
        let graph = try service(transport)
        let disabled = try service(transport, enabled: false)
        #expect(try await disabled.presence(accountID: profile.id, userIDs: ids).isEmpty)
        await #expect(throws: ChatServiceError.self) {
            try await graph.presence(accountID: AccountID("other"), userIDs: ids)
        }
        #expect(transport.recordedRequests().isEmpty)
        let inputs = ids + [UserID(ids[0].rawValue.lowercased()), UserID("not-an-object-id")]
        _ = try await graph.presence(accountID: profile.id, userIDs: inputs)
        let batches = try transport.recordedRequests().map { request in
            let body = try #require(request.httpBody)
            return try JSONDecoder().decode([String: [String]].self, from: body)["ids"] ?? []
        }
        #expect(batches.map(\.count) == [650, 1])
        #expect(Set(batches.joined()) == Set(ids.map { $0.rawValue.lowercased() }))
    }

    @Test("Separate presence consent only accepts the current user and never replaces chat access")
    @MainActor
    func separatePresence() async throws {
        let me = profile.userID.rawValue
        let client = UUID().uuidString
        let primary = MockHTTPTransport { _ in throw URLError(.badURL) }
        let workspace = AppCoordinator().addAccount(profile: profile, service: try service(primary, enabled: false))
        for id in ["another-user", me] {
            let transport = MockHTTPTransport { request in
                let url = try #require(request.url)
                let json: String
                switch url.lastPathComponent {
                case "token": json = #"{"access_token":"reader","expires_in":3600}"#
                case "me": json = #"{"id":"\#(id)","displayName":"Me"}"#
                case "organization": json = #"{"value":[]}"#
                case "getPresencesByUserId":
                    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer reader")
                    json = #"{"value":[{"id":"\#(me)","availability":"Busy"}]}"#
                default: throw URLError(.badURL)
                }
                return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            do {
                try await workspace.connectPresence(clientID: client, transport: transport) { url in
                    let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
                    let state = try #require(query.first { $0.name == "state" }?.value)
                    #expect(query.first { $0.name == "scope" }?.value == "offline_access User.Read Presence.Read.All")
                    return URL(string: "teamslite://auth/callback?code=ok&state=\(state)")!
                }
                #expect(id == me)
            } catch ChatServiceError.unavailable {
                #expect(id != me)
                #expect(workspace.presenceReader == nil)
            }
        }
        await workspace.refreshPresence()
        #expect(workspace.ownPresence == .busy)
        #expect(!workspace.canKeepGreen)
        #expect(primary.recordedRequests().isEmpty)
        workspace.signOut()
        #expect(workspace.presenceReader == nil)
    }


    @Test("Native Teams presence uses the Teams presence resource and maps availability")
    func nativeTeamsPresence() async throws {
        let peer = "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB"
        let store = InMemoryCredentialStore()
        try store.save(StoredAccountCredentials(
            accountID: profile.id, tenantID: profile.tenantID, userID: profile.userID,
            accessToken: "expired", refreshToken: "refresh", expiresAt: .distantPast
        ))
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            switch url.host {
            case "login.microsoftonline.com":
                let form = String(decoding: request.httpBody ?? Data(), as: UTF8.self).removingPercentEncoding ?? ""
                #expect(form.contains("client_id=\(EntraOAuthConfiguration.microsoftTeamsClientID)"))
                #expect(form.contains("scope=offline_access https://presence.teams.microsoft.com/.default"))
                return (Data(#"{"access_token":"presence-token","refresh_token":"rotated","expires_in":3600}"#.utf8),
                        HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            case "teams.cloud.microsoft":
                #expect(url.path == "/ups/global/v1/presence/getpresence")
                #expect(url.absoluteString.hasSuffix("/v1/presence/getpresence/"))
                #expect(request.httpMethod == "POST")
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer presence-token")
                #expect(request.value(forHTTPHeaderField: "x-ms-client-user-agent") == "Teams-V2-Desktop")
                let body = try JSONDecoder().decode([[String: String]].self, from: try #require(request.httpBody))
                #expect(body == [
                    ["mri": "8:orgid:\(profile.userID.rawValue)"],
                    ["mri": "8:orgid:\(peer.lowercased())"],
                ])
                let json = """
                [{"mri":"8:orgid:\(profile.userID.rawValue)","presence":{"availability":"Available","activity":"Available"}},
                 {"mri":"8:orgid:\(peer.lowercased())","presence":{"availability":"DoNotDisturb","activity":"DoNotDisturb"}},
                 {"mri":"8:orgid:other","presence":{"availability":"Offline"}}]
                """
                return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            default: throw URLError(.badURL)
            }
        }
        let session = RefreshingGraphTokenProvider(
            store: store, configuration: EntraOAuthConfiguration(), oauthClient: EntraOAuthClient(transport: transport)
        )
        let config = EntraOAuthConfiguration().graphConfiguration(for: profile, allowSend: true)
        let graph = GraphChatService(
            profile: profile, configuration: config,
            tokenProvider: SupplementalGraphTokenProvider(session: session), transport: transport
        )
        let result = try await graph.presence(accountID: profile.id, userIDs: [profile.userID, UserID(peer), UserID("other")])
        #expect(result == [profile.userID: .available, UserID(peer.lowercased()): .doNotDisturb])
        let saved = try #require(try store.load(for: profile.id))
        #expect(saved.refreshToken == "rotated")
    }

    @Test("Native Teams status uses the Teams presence resource and forceavailability")
    func nativeTeamsStatus() async throws {
        let store = InMemoryCredentialStore()
        try store.save(StoredAccountCredentials(
            accountID: profile.id, tenantID: profile.tenantID, userID: profile.userID,
            accessToken: "expired", refreshToken: "refresh", expiresAt: .distantPast
        ))
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            switch url.host {
            case "login.microsoftonline.com":
                let form = String(decoding: request.httpBody ?? Data(), as: UTF8.self).removingPercentEncoding ?? ""
                #expect(form.contains("scope=offline_access https://presence.teams.microsoft.com/.default"))
                return (Data(#"{"access_token":"presence-token","expires_in":3600}"#.utf8),
                        HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            case "teams.cloud.microsoft":
                #expect(url.path == "/ups/global/v1/me/forceavailability")
                #expect(url.absoluteString.hasSuffix("/v1/me/forceavailability/"))
                #expect(request.httpMethod == "PUT")
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer presence-token")
                #expect(request.value(forHTTPHeaderField: "x-ms-client-caller") == "setPresence")
                let body = try JSONDecoder().decode([String: String].self, from: try #require(request.httpBody))
                #expect(body == ["availability": "Busy"])
                return (Data(), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            default: throw URLError(.badURL)
            }
        }
        let session = RefreshingGraphTokenProvider(
            store: store, configuration: EntraOAuthConfiguration(), oauthClient: EntraOAuthClient(transport: transport)
        )
        let config = EntraOAuthConfiguration().graphConfiguration(for: profile, allowSend: true)
        let graph = GraphChatService(
            profile: profile, configuration: config,
            tokenProvider: SupplementalGraphTokenProvider(session: session), transport: transport
        )
        try await graph.setPreferredPresence(.busy, accountID: profile.id)
    }

    @Test("Presence refresh is throttled and optional consent errors clear stale statuses without disrupting chat")
    @MainActor
    func refresh() async throws {
        let peer = "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB"
        let me = profile.userID.rawValue
        let denied = OSAllocatedUnfairLock(initialState: false)
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            let json: String
            var status = 200
            switch url.path {
            case "/v1.0/me/chats":
                json = #"{"value":[{"id":"direct","chatType":"oneOnOne","members":[{"userId":"\#(peer)"}]}]}"#
            case "/v1.0/communications/getPresencesByUserId":
                let body = try #require(request.httpBody)
                #expect(try JSONDecoder().decode([String: [String]].self, from: body)["ids"] == [me, peer.lowercased()])
                if denied.withLock({ $0 }) { status = 403 }
                json = """
                {"value":[{"id":"\(me)","availability":"Available"},
                          {"id":"\(peer.lowercased())","availability":"DoNotDisturb"},
                          {"id":"other","availability":"Offline"}]}
                """
            default: throw URLError(.badURL)
            }
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        let app = AppCoordinator()
        let workspace = app.addAccount(profile: profile, service: try service(transport))
        #expect(!workspace.canMonitorPresence)
        await workspace.reconnect()
        #expect(workspace.canMonitorPresence)
        let chat = try #require(workspace.selectedConversation)
        await workspace.refreshPresence()
        await workspace.refreshPresence()
        #expect(transport.recordedRequests().count == 2)
        #expect(workspace.ownPresence == .available)
        #expect(workspace.presence(for: chat) == .doNotDisturb)
        #expect(workspace.presence(for: UserID("other")) == .unknown)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = FileAccountCacheStore(baseDirectory: directory)
        try cache.save(CachedWorkspaceSnapshot(
            accountID: profile.id, sessionGeneration: workspace.sessionGeneration, savedAt: Date(),
            conversations: [chat], messagesByChat: [:], draftsByChat: [:]
        ))
        let restored = AppCoordinator(cacheStore: cache).addAccount(profile: profile, service: try service(transport))
        restored.hydrateFromCacheOnly()
        #expect(!restored.canLoadPhotos)
        #expect(restored.canMonitorPresence)
        await restored.refreshPresence()
        #expect(restored.presence(for: chat) == .doNotDisturb)
        #expect(transport.recordedRequests().count == 3)

        denied.withLock { $0 = true }
        workspace.nextPresenceRefresh = .now
        await workspace.refreshPresence()
        #expect(workspace.presence(for: chat) == .unknown)
        #expect(workspace.ownPresence == .unknown)
        #expect(workspace.presenceError?.contains("403") == true)
        #expect(workspace.lastErrorMessage == nil)
        #expect(workspace.connectionState.isConnected)
        workspace.signOut()
        #expect(!workspace.canMonitorPresence)
    }
}
