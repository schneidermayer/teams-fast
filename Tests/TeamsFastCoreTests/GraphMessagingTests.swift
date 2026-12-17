import Foundation
import Testing
@testable import TeamsFastCore

@Suite("Microsoft Graph messaging")
struct GraphMessagingTests {
    private let profile = AccountProfile(
        id: AccountID("work"), displayName: "Work", userDisplayName: "Current User",
        userID: UserID("current"), tenantID: TenantID("tenant"), tenantName: "Work", badgeTone: .pine
    )
    private let generation = SessionGeneration(1)

    private func service(_ transport: MockHTTPTransport, channelWrite: Bool = true) throws -> GraphChatService {
        let store = InMemoryCredentialStore()
        try store.save(StoredAccountCredentials(
            accountID: profile.id, tenantID: profile.tenantID, userID: profile.userID, accessToken: "test-graph"
        ))
        var scopes = ["Chat.Read", "ChatMessage.Send", "Team.ReadBasic.All", "Channel.ReadBasic.All", "ChannelMessage.Read.All"]
        if channelWrite { scopes.append("ChannelMessage.Send") }
        return GraphChatService(
            profile: profile,
            configuration: GraphClientConfiguration(
                clientID: "client", tenantID: "tenant", scopes: scopes, allowSend: true
            ),
            tokenProvider: CredentialStoreTokenProvider(store: store),
            transport: transport
        )
    }

    @Test("Group discovery follows trusted pages once and sends and reacts in the chosen group")
    func groupMessages() async throws {
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-graph")
            #expect(url.host == "graph.microsoft.com")
            let json: String
            let status: Int
            switch (request.httpMethod, url.path) {
            case ("GET", "/v1.0/me/chats"):
                status = 200
                json = url.query == "page=2"
                    ? #"{"value":[{"id":"direct","chatType":"oneOnOne"},{"id":"19:group@thread.v2","chatType":"group","topic":"Ops"}],"@odata.nextLink":"https://graph.microsoft.com/v1.0/me/chats?page=2"}"#
                    : #"{"value":[{"id":"direct","chatType":"oneOnOne"}],"@odata.nextLink":"https://graph.microsoft.com/v1.0/me/chats?page=2"}"#
            case ("POST", "/v1.0/chats/19:group@thread.v2/messages"):
                status = 201
                let data = try #require(request.httpBody)
                let payload = try #require(JSONSerialization.jsonObject(with: data) as? [String: [String: String]])
                #expect(payload["body"] == ["contentType": "text", "content": "Hello <team>"])
                json = #"{"id":"123"}"#
            case ("POST", "/v1.0/chats/19:group@thread.v2/messages/123/setReaction"):
                status = 204
                let data = try #require(request.httpBody)
                #expect(try JSONDecoder().decode([String: String].self, from: data) == ["reactionType": "🎉"])
                json = ""
            default:
                Issue.record("Unexpected Graph request \(url)")
                throw URLError(.badURL)
            }
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        let service = try service(transport)
        let chats = try await service.listConversations(accountID: profile.id, sessionGeneration: generation)
        #expect(chats.map(\.kind) == [.direct, .group])
        let group = try #require(chats.last)
        #expect(group.title == "Ops")
        let destination = Destination(accountID: profile.id, sessionGeneration: generation, chatID: group.chatID)
        let sent = try await service.sendReply(SendReplyCommand(destination: destination, body: "Hello <team>"))
        #expect(sent.key.conversationKey == group.key)
        #expect(sent.isFromCurrentUser)
        let reactor = ReactionReactor(userID: profile.userID, displayName: profile.userDisplayName)
        let reacted = try await service.toggleReaction(ToggleReactionCommand(
            destination: destination, messageID: sent.messageID, emoji: "🎉", reactor: reactor, snapshot: sent
        ))
        #expect(reacted.hasReaction("🎉", from: profile.userID))
        #expect(transport.recordedRequests().count == 4)
    }

    @Test func fileOnlyMessage() async throws {
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            let json = #"{"value":[{"id":"100","attachments":[{"name":"Notes.pdf","contentType":"reference"}]}]}"#
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let service = try service(transport)
        let destination = Destination(accountID: profile.id, sessionGeneration: generation, chatID: ChatID("group"))
        let page = try await service.fetchMessages(for: destination, limit: 50)
        #expect(page.messages.map(\.body) == ["[File] Notes.pdf"])
    }

    @Test("Refreshing recent messages preserves the next older Graph page and the end of history")
    func historyRefresh() async throws {
        let base = "https://graph.microsoft.com/v1.0/me/chats/group/messages"
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            let json = switch url.query {
            case "page=3":
                #"{"value":[{"id":"25","body":{"content":"Oldest"}}]}"#
            case "page=2":
                #"{"value":[{"id":"50","body":{"content":"Older"}}],"@odata.nextLink":"\#(base)?page=3"}"#
            default:
                #"{"value":[{"id":"100","body":{"content":"New"}}],"@odata.nextLink":"\#(base)?page=2"}"#
            }
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let service = try service(transport)
        let destination = Destination(accountID: profile.id, sessionGeneration: generation, chatID: ChatID("group"))
        let newest = try await service.fetchMessages(for: destination, limit: 50)
        #expect(newest.hasMore)
        let older = try await service.fetchMessages(for: destination, limit: 50, before: MessageID("100"))
        #expect(older.messages.map(\.body) == ["Older"])
        let refresh = try await service.fetchMessages(for: destination, limit: 50)
        #expect(refresh.messages.map(\.body) == ["New"])
        #expect(refresh.hasMore)
        let oldest = try await service.fetchMessages(for: destination, limit: 50, before: MessageID("50"))
        #expect(oldest.messages.map(\.body) == ["Oldest"])
        #expect(!oldest.hasMore)
        let finalRefresh = try await service.fetchMessages(for: destination, limit: 50)
        #expect(!finalRefresh.hasMore)
        let end = try await service.fetchMessages(for: destination, limit: 50, before: MessageID("25"))
        #expect(end.messages.isEmpty)
        #expect(transport.recordedRequests().count == 5)
    }

    @Test("Visible channels share their team photo without colliding with user photos")
    @MainActor
    func teamPhotos() async throws {
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            #expect(request.httpMethod == "GET")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-graph")
            let body: String
            switch url.path {
            case "/v1.0/me/joinedTeams":
                body = #"{"value":[{"id":"current","displayName":"Team"}]}"#
            case "/v1.0/teams/current/channels":
                body = #"{"value":[{"id":"general"},{"id":"news"}]}"#
            case "/v1.0/teams/current/channels/general/messages":
                body = #"{"value":[]}"#
            case "/v1.0/teams/current/photo/$value":
                #expect(request.value(forHTTPHeaderField: "Accept") == "image/*")
                body = "team"
            case "/v1.0/me/photos/64x64/$value":
                body = "user"
            default:
                Issue.record("Unexpected Graph request \(url)")
                throw URLError(.badURL)
            }
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }

        let app = AppCoordinator()
        let workspace = app.addAccount(profile: profile, service: try service(transport))
        func photoCount() -> Int {
            transport.recordedRequests().filter { $0.url?.lastPathComponent == "$value" }.count
        }
        #expect(await workspace.teamPhoto(for: "current") == nil)
        #expect(transport.recordedRequests().isEmpty)
        await workspace.loadChannels()
        let data = try JSONEncoder().encode(workspace.conversations)
        let channels = try JSONDecoder().decode([Conversation].self, from: data)
        #expect(channels.map(\.teamID) == ["current", "current"])
        #expect(photoCount() == 0)
        async let general = workspace.teamPhoto(for: "current")
        async let news = workspace.teamPhoto(for: "current")
        let photos = await [general, news]
        #expect(photos == [Data("team".utf8), Data("team".utf8)])
        #expect(await workspace.profilePhoto(for: profile.userID) == Data("user".utf8))
        #expect(await workspace.teamPhoto(for: "current") == Data("team".utf8))
        app.removeAccount(profile.id)
        #expect(await workspace.teamPhoto(for: "current") == nil)
        #expect(photoCount() == 2)
    }

    @Test("Channel discovery, expanded replies, pagination, sends and reactions use persisted team and channel IDs")
    func channelThreads() async throws {
        let channelPath = "/v1.0/teams/team-a/channels/19:rd@thread.tacv2/messages"
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            #expect(url.host == "graph.microsoft.com")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-graph")
            let json: String
            let status: Int
            switch (request.httpMethod, url.path) {
            case ("GET", "/v1.0/me/joinedTeams"):
                status = 200
                json = #"{"value":[{"id":"team-a","displayName":"Engineering"}]}"#
            case ("GET", "/v1.0/teams/team-a/channels"):
                status = 200
                json = #"{"value":[{"id":"19:rd@thread.tacv2","displayName":"Research"}],"@odata.nextLink":"https://untrusted.example/channels"}"#
            case ("GET", channelPath):
                #expect(url.query?.contains("$expand=replies") == true)
                status = 200
                json = """
                {"value":[{
                  "id":"100", "createdDateTime":"2026-12-01T08:00:00Z","body":{"content":"Root"},
                  "replies":[{"id":"101","createdDateTime":"2026-12-01T09:00:00Z","body":{"content":"Reply"},
                     "reactions":[
                       {"reactionType":"like","user":{"user":{"id":"current"}}},
                       {"reactionType":"👍","user":{"user":{"id":"peer","displayName":"Peer"}}},
                       {"reactionType":"custom","user":{"user":{"id":"other"}}}
                     ]}],
                  "replies@odata.nextLink":"https://graph.microsoft.com\(channelPath)/100/replies?page=2"
                }]}
                """
            case ("GET", channelPath + "/100/replies"):
                #expect(url.query == "page=2")
                status = 200
                json = #"{"value":[{"id":"102","createdDateTime":"2026-12-01T10:00:00Z","body":{"content":"Another reply"}}]}"#
            case ("POST", channelPath + "/100/replies/101/unsetReaction"):
                status = 204
                let data = try #require(request.httpBody)
                #expect(try JSONDecoder().decode([String: String].self, from: data) == ["reactionType": "👍"])
                json = ""
            case ("POST", channelPath + "/100/replies"):
                status = 201
                json = #"{"id":"103","replyToId":"100"}"#
            case ("POST", channelPath):
                status = 201
                json = #"{"id":"104"}"#
            default:
                Issue.record("Unexpected Graph request \(url)")
                throw URLError(.badURL)
            }
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        let discovery = try service(transport)
        let channels = try await discovery.listChannels(accountID: profile.id, sessionGeneration: generation)
        let channel = try #require(channels.first)
        #expect(channel.kind == .channel)
        #expect(channel.title == "Research")
        #expect(channel.subtitle == "Engineering")
        #expect(GraphChatService.channelID(channel.chatID) == "19:rd@thread.tacv2")

        let service = try service(transport)
        let destination = Destination(accountID: profile.id, sessionGeneration: generation, chatID: channel.chatID)
        let page = try await service.fetchMessages(for: destination, limit: 50)
        #expect(page.messages.map(\.body) == ["Root", "Reply", "Another reply"])
        #expect(page.messages.map(\.parentMessageID) == [nil, MessageID("100"), MessageID("100")])
        let reply = try #require(page.messages.first { $0.messageID == MessageID("101") })
        #expect(reply.reactions.map(\.count) == [2])
        #expect(reply.hasReaction("👍", from: profile.userID))
        let updated = try await service.toggleReaction(ToggleReactionCommand(
            destination: destination, messageID: reply.messageID, emoji: "👍",
            reactor: ReactionReactor(userID: profile.userID, displayName: profile.userDisplayName), snapshot: reply
        ))
        #expect(!updated.hasReaction("👍", from: profile.userID))
        #expect(updated.reactions.first?.reactors.first?.displayName == "Peer")

        let thread = Destination(
            accountID: profile.id, sessionGeneration: generation, chatID: channel.chatID,
            threadRootMessageID: MessageID("100")
        )
        let sent = try await service.sendReply(SendReplyCommand(destination: thread, body: "Thread"))
        #expect(sent.parentMessageID == MessageID("100"))
        let root = try await service.sendReply(SendReplyCommand(destination: destination, body: "New post"))
        #expect(root.parentMessageID == nil)
        #expect(root.key.conversationKey == channel.key)
        #expect(transport.recordedRequests().count == 7)
    }

    @Test("A forbidden team leaves other channels usable, and pagination stays on the original collection")
    func partialDiscovery() async throws {
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            let status: Int
            let json: String
            switch url.path {
            case "/v1.0/me/joinedTeams":
                status = 200
                json = #"{"value":[{"id":"closed"},{"id":"open"}]}"#
            case "/v1.0/teams/closed/channels":
                status = 403
                json = "{}"
            case "/v1.0/teams/open/channels":
                status = 200
                json = #"{"value":[{"id":"general"}],"@odata.nextLink":"https://graph.microsoft.com/v1.0/me/messages"}"#
            default:
                Issue.record("Unexpected Graph request \(url)")
                throw URLError(.badURL)
            }
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        let service = try service(transport)
        let channels = try await service.listChannels(accountID: profile.id, sessionGeneration: generation)
        #expect(channels.map(\.title) == ["general"])
        #expect(transport.recordedRequests().count == 3)
    }

    @Test("Channel writes require their own permission and mismatched reaction snapshots never reach Graph")
    func writeIsolation() async throws {
        let transport = MockHTTPTransport { _ in throw URLError(.badURL) }
        let service = try service(transport, channelWrite: false)
        let channel = Destination(
            accountID: profile.id, sessionGeneration: generation, chatID: ChatID("graph-channel/team-a/channel")
        )
        let reactor = ReactionReactor(userID: profile.userID, displayName: profile.userDisplayName)
        let id = MessageID("shared")
        await #expect(throws: ChatServiceError.self) {
            _ = try await service.sendReply(SendReplyCommand(destination: channel, body: "Blocked"))
        }
        await #expect(throws: ChatServiceError.self) {
            _ = try await service.toggleReaction(ToggleReactionCommand(
                destination: channel, messageID: id, emoji: "👍", reactor: reactor
            ))
        }
        let chat = Destination(accountID: profile.id, sessionGeneration: generation, chatID: ChatID("group"))
        let stale = ChatMessage(
            key: MessageKey(accountID: AccountID("other"), chatID: chat.chatID, messageID: id),
            senderName: "Peer", isFromCurrentUser: false, body: "Other account", timestamp: Date()
        )
        await #expect(throws: ChatServiceError.self) {
            _ = try await service.toggleReaction(ToggleReactionCommand(
                destination: chat, messageID: id, emoji: "👍", reactor: reactor, snapshot: stale
            ))
        }
        #expect(transport.recordedRequests().isEmpty)
    }
}
