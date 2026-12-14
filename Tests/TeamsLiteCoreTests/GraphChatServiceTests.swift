import Foundation
import os
import Testing
@testable import TeamsLiteCore

private final class MockHTTPTransport: HTTPTransport, Sendable {
    private struct State {
        var handler: @Sendable (URLRequest) throws -> (Data, HTTPURLResponse)
        var requests: [URLRequest] = []
    }

    private let state: OSAllocatedUnfairLock<State>

    init(handler: @escaping @Sendable (URLRequest) throws -> (Data, HTTPURLResponse)) {
        self.state = OSAllocatedUnfairLock(initialState: State(handler: handler))
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try state.withLock { s in
            s.requests.append(request)
            return try s.handler(request)
        }
    }

    func recordedRequests() -> [URLRequest] {
        state.withLock { $0.requests }
    }
}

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
                      "createdDateTime": "2026-12-14T08:25:00Z",
                      "from": { "user": { "id": "u-2", "displayName": "Elena Novak" } },
                      "body": { "contentType": "html", "content": "<p>Hello &amp; welcome to <b>teams-lite</b>!</p>" }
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
        #expect(page.messages.first?.body == "Hello & welcome to teams-lite!")
        #expect(page.messages.first?.senderName == "Elena Novak")

        // Read-only mode blocks sendReply and toggleReaction.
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
        // Zero background polling requests occurred while idle.
        #expect(transport.recordedRequests().count == countAfterLoad)

        // Explicit manual refresh triggers a request.
        await w1.refresh()
        #expect(transport.recordedRequests().count > countAfterLoad)
    }
}
