import Foundation
import Testing
@testable import TeamsLiteCore

@Suite("Microsoft Teams native chat transport")
struct TeamsNativeChatServiceTests {
    @Test("Authz, conversation mapping, message history, and pagination stay on the returned Teams service")
    func nativeConversationAndMessageLifecycle() async throws {
        let profile = AccountProfile(
            id: AccountID("native-a"), displayName: "SBB", userDisplayName: "Native User",
            userID: UserID("user-a"), tenantID: TenantID("tenant-a"), tenantName: "SBB", badgeTone: .cobalt
        )
        let store = InMemoryCredentialStore()
        try store.save(StoredAccountCredentials(
            accountID: profile.id, tenantID: profile.tenantID, userID: profile.userID,
            accessToken: "aad-a", refreshToken: "refresh-a",
            scopes: ["https://api.spaces.skype.com/.default"]
        ))
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            if url.path == "/api/authsvc/v1.0/authz" {
                #expect(request.httpMethod == "POST")
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer aad-a")
                #expect(request.value(forHTTPHeaderField: "User-Agent") == EntraOAuthConfiguration.microsoftTeamsUserAgent)
                #expect(request.value(forHTTPHeaderField: "ms-teams-authz-type") == "TokenRefresh")
                let json = #"{"tokens":{"skypeToken":"skype-a"},"regionGtms":{"chatService":"https://eu-prod.asyncgw.teams.microsoft.com"}}"#
                return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            #expect(url.host == "eu-prod.asyncgw.teams.microsoft.com")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer aad-a")
            #expect(request.value(forHTTPHeaderField: "Authentication") == "skypetoken=skype-a")
            #expect(request.value(forHTTPHeaderField: "User-Agent") == EntraOAuthConfiguration.microsoftTeamsUserAgent)

            if url.path == "/v1/users/ME/conversations" {
                let json = """
                {"conversations":[
                  {"id":"19:direct@unq.gbl.spaces","type":"Conversation",
                   "members":[{"id":"8:orgid:user-a","friendlyname":"Native User"},{"id":"8:orgid:user-b","friendlyname":"Other Person"}],
                   "threadProperties":{"uniquerosterthread":"true"},
                   "properties":{"consumptionhorizon":"100;100"},
                   "lastMessage":{"id":"200","from":"https://example.test/8:orgid:user-b","originalarrivaltime":"2026-12-14T08:30:00Z"}},
                  {"id":"19:group@thread.v2","threadProperties":{"topic":"Release Room"},
                   "lastMessage":{"id":"300","from":"https://example.test/8:orgid:user-a","originalarrivaltime":"2026-12-14T09:30:00Z"}}
                ]}
                """
                return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            if url.path == "/v1/users/ME/conversations/19:direct@unq.gbl.spaces/messages" {
                let older = url.query?.contains("startTime=50") == true
                let json = older
                    ? #"{"messages":[{"id":"50","from":"8:orgid:user-b","imdisplayname":"Other Person","messagetype":"Text","content":"Older","composetime":"2026-12-14T07:00:00Z"}],"_metadata":{}}"#
                    : #"{"messages":[{"id":"100","from":"8:orgid:user-b","imdisplayname":"Other Person","messagetype":"Text","content":"Root","composetime":"2026-12-14T08:00:00Z"},{"id":"200","from":"8:orgid:user-b","imdisplayname":"Other Person","messagetype":"RichText/Html","content":"<p>Hello &amp; <b>Teams</b></p>","composetime":"2026-12-14T08:30:00Z","properties":{"parentMessageId":100}}],"_metadata":{"backwardLink":"https://eu-prod.asyncgw.teams.microsoft.com/v1/users/ME/conversations/19%3Adirect%40unq.gbl.spaces/messages?view=msnp24Equivalent&pageSize=50&startTime=50"}}"#
                return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            Issue.record("Unexpected Teams native request: \(url.absoluteString)")
            throw URLError(.badURL)
        }
        let service = TeamsNativeChatService(
            profile: profile,
            configuration: GraphClientConfiguration(
                clientID: EntraOAuthConfiguration.microsoftTeamsClientID,
                tenantID: "tenant-a", scopes: ["https://api.spaces.skype.com/.default"]
            ),
            tokenProvider: CredentialStoreTokenProvider(store: store),
            transport: transport
        )

        let conversations = try await service.listConversations(accountID: profile.id, sessionGeneration: SessionGeneration(1))
        #expect(conversations.count == 2)
        #expect(conversations[0].title == "Other Person")
        #expect(conversations[0].kind == .direct)
        #expect(conversations[0].unreadCount == 1)
        #expect(conversations[1].title == "Release Room")
        #expect(conversations[1].unreadCount == 0)
        #expect(service.isReadOnly)
        #expect(!service.supportsCalendar)
        #expect(!service.supportsMail)

        let destination = Destination(
            accountID: profile.id, sessionGeneration: SessionGeneration(1), chatID: ChatID("19:direct@unq.gbl.spaces")
        )
        let page = try await service.fetchMessages(for: destination, limit: 50)
        #expect(page.messages.map(\.body) == ["Root", "Hello & Teams"])
        #expect(page.messages[1].parentMessageID == MessageID("100"))
        #expect(page.hasMore)

        let older = try await service.fetchMessages(for: destination, limit: 50, before: MessageID("100"))
        #expect(older.messages.map(\.body) == ["Older"])
        #expect(!older.hasMore)
        #expect(transport.recordedRequests().filter { $0.url?.path == "/api/authsvc/v1.0/authz" }.count == 1)
    }

    @Test("Persisted native accounts restore the native service and their own credentials")
    @MainActor
    func nativeAccountRestoreUsesNativeService() throws {
        let profile = AccountProfile(
            id: AccountID("native-restore"), displayName: "Native", userDisplayName: "Native",
            userID: UserID("user"), tenantID: TenantID("tenant"), tenantName: "Native", badgeTone: .cobalt
        )
        let configuration = GraphClientConfiguration(
            clientID: EntraOAuthConfiguration.microsoftTeamsClientID,
            tenantID: "tenant", scopes: ["https://api.spaces.skype.com/.default"]
        )
        let store = InMemoryCredentialStore()
        let registry = InMemoryAccountRegistryStore()
        let coordinator = AppCoordinator(credentialStore: store, accountRegistry: registry)
        try coordinator.connectGraphAccount(
            profile: profile, configuration: configuration,
            credentials: StoredAccountCredentials(
                accountID: profile.id, tenantID: profile.tenantID, userID: profile.userID, accessToken: "native-token"
            ),
            oauthClient: EntraOAuthClient(transport: MockHTTPTransport { _ in throw URLError(.badURL) })
        )
        let restored = AppCoordinator(credentialStore: store, accountRegistry: registry)
        let workspaces = restored.restorePersistedAccounts()
        #expect(workspaces.count == 1)
        #expect(workspaces.first?.service is TeamsNativeChatService)
        #expect(try store.load(for: profile.id)?.accessToken == "native-token")
    }

    @Test("Untrusted pagination hosts never receive account tokens")
    func paginationRejectsForeignHost() async throws {
        let profile = AccountProfile(
            id: AccountID("native-host"), displayName: "Native", userDisplayName: "Native",
            userID: UserID("user"), tenantID: TenantID("tenant"), tenantName: "Native", badgeTone: .cobalt
        )
        let store = InMemoryCredentialStore()
        try store.save(StoredAccountCredentials(accountID: profile.id, tenantID: profile.tenantID, userID: profile.userID, accessToken: "aad"))
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            if url.path == "/api/authsvc/v1.0/authz" {
                let json = #"{"tokens":{"skypeToken":"skype"},"regionGtms":{"chatService":"https://eu-prod.asyncgw.teams.microsoft.com"}}"#
                return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            let json = #"{"messages":[],"_metadata":{"backwardLink":"https://attacker.example/tokens"}}"#
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let service = TeamsNativeChatService(
            profile: profile,
            configuration: GraphClientConfiguration(clientID: "client", tenantID: "tenant", scopes: ["https://api.spaces.skype.com/.default"]),
            tokenProvider: CredentialStoreTokenProvider(store: store), transport: transport
        )
        let destination = Destination(accountID: profile.id, sessionGeneration: SessionGeneration(1), chatID: ChatID("19:chat"))
        let page = try await service.fetchMessages(for: destination, limit: 50)
        #expect(!page.hasMore)
        #expect(transport.recordedRequests().allSatisfy { $0.url?.host != "attacker.example" })
    }
}
