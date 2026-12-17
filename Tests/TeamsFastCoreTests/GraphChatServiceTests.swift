import Foundation
import Testing
@testable import TeamsFastCore

@Suite("Read-Only Microsoft Graph Adapter")
struct GraphChatServiceTests {
    private func makeProfile(id: String, name: String, userID: String, tenantID: String) -> AccountProfile {
        AccountProfile(
            id: AccountID(id),
            displayName: name,
            userDisplayName: "\(name) User",
            userID: UserID(userID),
            tenantID: TenantID(tenantID),
            tenantName: "\(name) Org",
            badgeTone: .cobalt
        )
    }

    @Test("Parses /me/chats and /me/chats/{id}/messages with HTML stripping and enforces read-only default")
    func graphReadOnlyChatsAndMessages() async throws {
        let store = InMemoryCredentialStore()
        let profile = makeProfile(id: "acct-graph-1", name: "Northwind", userID: "u-1", tenantID: "t-1")
        try store.save(StoredAccountCredentials(
            accountID: profile.id,
            tenantID: profile.tenantID,
            userID: profile.userID,
            accessToken: "mock-token-1",
            scopes: ["Chat.Read"]
        ))

        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer mock-token-1")

            let json: String
            if url.path.hasSuffix("/me/chats") {
                json = """
                {
                  "value": [
                    {
                      "id": "chat-19",
                      "topic": "Release Sync",
                      "chatType": "group",
                      "lastUpdatedDateTime": "2026-12-14T08:30:00Z"
                    }
                  ]
                }
                """
            } else {
                json = """
                {
                  "value": [
                    {
                      "id": "gm-1",
                      "createdDateTime": "2026-12-14T08:25:00.500Z",
                      "from": { "user": { "id": "u-2", "displayName": "Elena Novak" } },
                      "body": { "contentType": "html", "content": "<p>Hello &amp; welcome to <b>teams-fast</b>!</p>" }
                    }
                  ]
                }
                """
            }
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(json.utf8), response)
        }

        let service = GraphChatService(
            profile: profile,
            configuration: GraphClientConfiguration(clientID: "client-1", tenantID: "t-1"),
            tokenProvider: CredentialStoreTokenProvider(store: store),
            transport: transport
        )

        let conversations = try await service.listConversations(accountID: profile.id, sessionGeneration: SessionGeneration(1))
        #expect(conversations.count == 1)
        #expect(conversations.first?.title == "Release Sync")
        #expect(conversations.first?.kind == .group)

        let dest = Destination(accountID: profile.id, sessionGeneration: SessionGeneration(1), chatID: ChatID("chat-19"))
        let page = try await service.fetchMessages(for: dest, limit: 20)
        #expect(page.messages.count == 1)
        #expect(page.messages.first?.body == "Hello & welcome to teams-fast!")
        #expect(page.messages.first?.senderName == "Elena Novak")
        let updated = try #require(conversations.first?.lastActivityAt)
        #expect(page.messages.first?.timestamp == updated.addingTimeInterval(-299.5))

        await #expect(throws: ChatServiceError.self) {
            _ = try await service.sendReply(SendReplyCommand(destination: dest, body: "Blocked"))
        }
        await #expect(throws: ChatServiceError.self) {
            _ = try await service.toggleReaction(ToggleReactionCommand(
                destination: dest,
                messageID: MessageID("gm-1"),
                emoji: "👍",
                reactor: ReactionReactor(userID: profile.userID, displayName: profile.userDisplayName)
            ))
        }
    }

    @Test("429 Too Many Requests with Retry-After maps cleanly to rateLimited without retry loops")
    func graphRateLimitHandling() async throws {
        let store = InMemoryCredentialStore()
        let profile = makeProfile(id: "acct-graph-rl", name: "Throttled", userID: "u-rl", tenantID: "t-rl")
        try store.save(StoredAccountCredentials(
            accountID: profile.id,
            tenantID: profile.tenantID,
            userID: profile.userID,
            accessToken: "mock-token-rl",
            scopes: ["Chat.Read"]
        ))

        let transport = MockHTTPTransport { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 429,
                httpVersion: nil,
                headerFields: ["Retry-After": "45"]
            )!
            return (Data(), response)
        }

        let service = GraphChatService(
            profile: profile,
            configuration: GraphClientConfiguration(clientID: "client-rl", tenantID: "t-rl"),
            tokenProvider: CredentialStoreTokenProvider(store: store),
            transport: transport
        )

        do {
            _ = try await service.listConversations(accountID: profile.id, sessionGeneration: SessionGeneration(1))
            Issue.record("Expected rateLimited error")
        } catch let error as ChatServiceError {
            #expect(error == .rateLimited(retryAfterSeconds: 45))
        }
        #expect(transport.recordedRequests().count == 1)
    }

    @Test("Teams Graph requests use captured client metadata and preserve authorization diagnostics")
    func teamsGraphMetadataAndAuthorizationDiagnostics() async throws {
        let store = InMemoryCredentialStore()
        let profile = makeProfile(id: "acct-graph-teams", name: "Teams", userID: "u-teams", tenantID: "t-teams")
        try store.save(StoredAccountCredentials(
            accountID: profile.id, tenantID: profile.tenantID, userID: profile.userID, accessToken: "mock-teams"
        ))
        let transport = MockHTTPTransport { request in
            #expect(request.value(forHTTPHeaderField: "User-Agent") == EntraOAuthConfiguration.microsoftTeamsUserAgent)
            #expect(request.value(forHTTPHeaderField: "client-request-id")?.isEmpty == false)
            let body = Data(#"{"error":{"code":"Authorization_RequestDenied","message":"Insufficient privileges for chats."}}"#.utf8)
            return (body, HTTPURLResponse(url: request.url!, statusCode: 403, httpVersion: nil, headerFields: nil)!)
        }
        let service = GraphChatService(
            profile: profile,
            configuration: GraphClientConfiguration(clientID: EntraOAuthConfiguration.microsoftTeamsClientID, tenantID: "t-teams"),
            tokenProvider: CredentialStoreTokenProvider(store: store),
            transport: transport
        )
        do {
            _ = try await service.listConversations(accountID: profile.id, sessionGeneration: SessionGeneration(1))
            Issue.record("Expected Graph authorization error")
        } catch {
            #expect(error.localizedDescription.contains("Authorization_RequestDenied"))
            #expect(error.localizedDescription.contains("Insufficient privileges for chats."))
        }
    }

    @Test("Two Graph workspaces stay isolated and only refresh on explicit manual request")
    @MainActor
    func twoGraphWorkspacesIsolatedAndManualRefreshOnly() async throws {
        let store = InMemoryCredentialStore()
        let p1 = makeProfile(id: "acct-g1", name: "Alpha", userID: "u-a", tenantID: "t-a")
        let p2 = makeProfile(id: "acct-g2", name: "Beta", userID: "u-b", tenantID: "t-b")

        try store.save(StoredAccountCredentials(accountID: p1.id, tenantID: p1.tenantID, userID: p1.userID, accessToken: "tok-a"))
        try store.save(StoredAccountCredentials(accountID: p2.id, tenantID: p2.tenantID, userID: p2.userID, accessToken: "tok-b"))

        let transport = MockHTTPTransport { request in
            let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
            let isAlpha = auth == "Bearer tok-a"
            let url = request.url!
            let json: String
            if url.path.hasSuffix("/me/chats") {
                json = """
                { "value": [{ "id": "shared-chat", "topic": "\(isAlpha ? "Alpha Room" : "Beta Room")", "chatType": "group" }] }
                """
            } else {
                json = """
                { "value": [{ "id": "m1", "createdDateTime": "2026-12-14T08:00:00Z", "from": { "user": { "id": "other", "displayName": "Peer" } }, "body": { "contentType": "text", "content": "\(isAlpha ? "Alpha secret" : "Beta secret")" } }] }
                """
            }
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(json.utf8), response)
        }

        let s1 = GraphChatService(profile: p1, configuration: GraphClientConfiguration(clientID: "c1", tenantID: "t-a"), tokenProvider: CredentialStoreTokenProvider(store: store), transport: transport)
        let s2 = GraphChatService(profile: p2, configuration: GraphClientConfiguration(clientID: "c2", tenantID: "t-b"), tokenProvider: CredentialStoreTokenProvider(store: store), transport: transport)

        let coordinator = AppCoordinator(credentialStore: store)
        let w1 = coordinator.addAccount(profile: p1, service: s1)
        let w2 = coordinator.addAccount(profile: p2, service: s2)
        await coordinator.loadAll()

        #expect(w1.messages(for: ChatID("shared-chat")).first?.body == "Alpha secret")
        #expect(w2.messages(for: ChatID("shared-chat")).first?.body == "Beta secret")

        let countAfterLoad = transport.recordedRequests().count
        try await Task.sleep(for: .milliseconds(50))
        #expect(transport.recordedRequests().count == countAfterLoad)

        await w1.refresh()
        #expect(transport.recordedRequests().count > countAfterLoad)
    }

    @Test("Expands members for 1:1 and untitled group titles, infers unread via viewpoint, and filters system events")
    func graphMembersExpansionViewpointAndHTMLNewlines() async throws {
        let store = InMemoryCredentialStore()
        let profile = makeProfile(id: "acct-graph-members", name: "Contoso", userID: "u-self", tenantID: "t-c")
        try store.save(StoredAccountCredentials(
            accountID: profile.id,
            tenantID: profile.tenantID,
            userID: profile.userID,
            accessToken: "tok-members"
        ))

        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            let query = url.query ?? ""
            let json: String
            if url.path.hasSuffix("/me/chats") {
                #expect(query.contains("$expand=members,lastMessagePreview"))
                json = """
                {
                  "value": [
                    {
                      "id": "chat-dm",
                      "topic": null,
                      "chatType": "oneOnOne",
                      "lastUpdatedDateTime": "2026-12-14T08:00:00Z",
                      "lastMessagePreview": {
                        "createdDateTime": "2026-12-14T10:00:00Z",
                        "body": {"contentType":"html","content":"<p>Hi<br>Clara</p>"}
                      },
                      "viewpoint": { "lastMessageReadDateTime": "2026-12-14T09:00:00Z" },
                      "members": [
                        { "displayName": "Contoso User", "userId": "u-self" },
                        { "displayName": "Clara Weiss", "userId": "u-clara" }
                      ]
                    },
                    {
                      "id": "chat-group",
                      "topic": "",
                      "chatType": "group",
                      "lastUpdatedDateTime": "2026-12-14T10:00:00Z",
                      "lastMessagePreview": {
                        "createdDateTime": "2026-12-14T08:00:00Z",
                        "from": {"user":{"id":"u-a","displayName":"Amina"}},
                        "body": {"contentType":"text","content":"All set"}
                      },
                      "viewpoint": { "lastMessageReadDateTime": "2026-12-14T09:00:00Z" },
                      "members": [
                        { "displayName": "Contoso User", "userId": "u-self" },
                        { "displayName": "Amina", "userId": "u-a" },
                        { "displayName": "Ben", "userId": "u-b" }
                      ]
                    }
                  ]
                }
                """
            } else {
                json = """
                {
                  "value": [
                    {
                      "id": "sys-1",
                      "messageType": "systemEventMessage",
                      "createdDateTime": "2026-12-14T09:50:00Z",
                      "body": { "contentType": "html", "content": "<systemEventMessage/>" }
                    },
                    {
                      "id": "m-html",
                      "messageType": "message",
                      "createdDateTime": "2026-12-14T09:55:00Z",
                      "from": { "user": { "id": "u-clara", "displayName": "Clara Weiss" } },
                      "body": { "contentType": "html", "content": "<p>First line</p><p>Second line<br/>Third line</p>" }
                    }
                  ]
                }
                """
            }
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }

        let service = GraphChatService(
            profile: profile,
            configuration: GraphClientConfiguration(clientID: "c", tenantID: "t-c"),
            tokenProvider: CredentialStoreTokenProvider(store: store),
            transport: transport
        )

        #expect(service.isReadOnly == true)

        let chats = try await service.listConversations(accountID: profile.id, sessionGeneration: SessionGeneration(1))
        #expect(chats.count == 2)

        let dm = try #require(chats.first(where: { $0.chatID == ChatID("chat-dm") }))
        #expect(dm.title == "Clara Weiss")
        #expect(dm.participants == ["Contoso User", "Clara Weiss"])
        #expect(dm.unreadCount == 1)
        #expect(dm.preview == "Hi Clara")

        let group = try #require(chats.first(where: { $0.chatID == ChatID("chat-group") }))
        #expect(group.title == "Amina, Ben")
        #expect(group.unreadCount == 0)
        #expect(group.preview == "Amina: All set")

        let dest = Destination(accountID: profile.id, sessionGeneration: SessionGeneration(1), chatID: ChatID("chat-dm"))
        let page = try await service.fetchMessages(for: dest, limit: 20)
        #expect(page.messages.count == 1)
        #expect(page.messages.first?.body == "First line\nSecond line\nThird line")
    }

    @Test("Follows trusted @odata.nextLink for older pages and rejects untrusted pagination hosts")
    func graphPaginationAndNextLinkHostValidation() async throws {
        let store = InMemoryCredentialStore()
        let profile = makeProfile(id: "acct-graph-page", name: "PageOrg", userID: "u-p", tenantID: "t-p")
        try store.save(StoredAccountCredentials(
            accountID: profile.id,
            tenantID: profile.tenantID,
            userID: profile.userID,
            accessToken: "tok-page"
        ))

        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            let query = url.query ?? ""
            let json: String
            if query.contains("skiptoken=page2") {
                json = """
                {
                  "value": [
                    {
                      "id": "m-old",
                      "createdDateTime": "2026-12-14T08:00:00Z",
                      "from": { "user": { "id": "u-2", "displayName": "Peer" } },
                      "body": { "contentType": "text", "content": "Older message" }
                    }
                  ],
                  "@odata.nextLink": "https://evil.example.com/steal-token"
                }
                """
            } else {
                json = """
                {
                  "value": [
                    {
                      "id": "m-new",
                      "createdDateTime": "2026-12-14T09:00:00Z",
                      "from": { "user": { "id": "u-2", "displayName": "Peer" } },
                      "body": { "contentType": "text", "content": "Newer message" }
                    }
                  ],
                  "@odata.nextLink": "https://graph.microsoft.com/v1.0/me/chats/chat-p/messages?skiptoken=page2"
                }
                """
            }
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }

        let service = GraphChatService(
            profile: profile,
            configuration: GraphClientConfiguration(clientID: "c", tenantID: "t-p", allowSend: true),
            tokenProvider: CredentialStoreTokenProvider(store: store),
            transport: transport
        )
        #expect(service.isReadOnly == false)

        let dest = Destination(accountID: profile.id, sessionGeneration: SessionGeneration(1), chatID: ChatID("chat-p"))
        let firstPage = try await service.fetchMessages(for: dest, limit: 20)
        #expect(firstPage.hasMore == true)
        #expect(firstPage.messages.map(\.messageID) == [MessageID("m-new")])

        let secondPage = try await service.fetchMessages(for: dest, limit: 20, before: MessageID("m-new"))
        #expect(secondPage.messages.map(\.messageID) == [MessageID("m-old")])
        #expect(secondPage.hasMore == false)
        #expect(transport.recordedRequests().allSatisfy { $0.url?.host == "graph.microsoft.com" })
    }
}
