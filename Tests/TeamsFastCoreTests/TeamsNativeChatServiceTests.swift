import Foundation
import Testing
@testable import TeamsFastCore

@Suite("Microsoft Teams native chat transport")
struct TeamsNativeChatServiceTests {
    @Test("Authz, conversation mapping, message history, and pagination stay on the returned Teams service")
    func nativeConversationAndMessageLifecycle() async throws {
        let profile = AccountProfile(
            id: AccountID("native-a"), displayName: "Northwind", userDisplayName: "Native User",
            userID: UserID("user-a"), tenantID: TenantID("tenant-a"), tenantName: "Northwind", badgeTone: .cobalt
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
                let base = "https://eu-prod.asyncgw.teams.microsoft.com/v1/users/ME/conversations/19%3Adirect%40unq.gbl.spaces/messages"
                let json = switch url.query {
                case "startTime=25":
                    #"{"messages":[{"id":"25","content":"Oldest"}]}"#
                case "startTime=50":
                    #"{"messages":[{"id":"50","content":"Older"}],"_metadata":{"backwardLink":"\#(base)?startTime=25"}}"#
                default:
                    """
                    {"messages":[
                      {"id":"100","from":"8:orgid:user-b","imdisplayname":"Other Person","messagetype":"Text","content":"Root","composetime":"2026-12-14T08:00:00Z"},
                      {"id":"200","from":"8:orgid:user-b","imdisplayname":"Other Person","messagetype":"RichText/Html","content":"<p>Hello &amp; <b>Teams</b></p>","composetime":"2026-12-14T08:30:00Z","properties":{"parentMessageId":100}}
                    ],"_metadata":{"backwardLink":"\(base)?startTime=50"}}
                    """
                }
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
        #expect(conversations[0].peerID == UserID("user-b"))
        #expect(conversations[0].subtitle == nil)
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
        #expect(page.messages[1].senderID == UserID("user-b"))
        #expect(page.hasMore)

        let older = try await service.fetchMessages(for: destination, limit: 50, before: MessageID("100"))
        #expect(older.messages.map(\.body) == ["Older"])
        #expect(older.hasMore)
        let refresh = try await service.fetchMessages(for: destination, limit: 50)
        #expect(refresh == page)
        let oldest = try await service.fetchMessages(for: destination, limit: 50, before: MessageID("50"))
        #expect(oldest.messages.map(\.body) == ["Oldest"])
        #expect(!oldest.hasMore)
        let finalRefresh = try await service.fetchMessages(for: destination, limit: 50)
        #expect(!finalRefresh.hasMore)
        let end = try await service.fetchMessages(for: destination, limit: 50, before: MessageID("25"))
        #expect(end.messages.isEmpty)
        #expect(transport.recordedRequests().count == 7)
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

extension TeamsNativeChatServiceTests {
    private func service(
        writable: Bool = true,
        channels: Bool = true,
        handler: @escaping @Sendable (URLRequest) throws -> (String, Int)
    ) throws -> TeamsNativeChatService {
        let profile = AccountProfile(
            id: AccountID("native-write"), displayName: "Acme", userDisplayName: "Ava",
            userID: UserID("ava"), tenantID: TenantID("acme"), tenantName: "Acme", badgeTone: .cobalt
        )
        let store = InMemoryCredentialStore()
        try store.save(StoredAccountCredentials(
            accountID: profile.id, tenantID: profile.tenantID, userID: profile.userID, accessToken: "acme-account"
        ))
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer acme-account")
            let json: String
            let status: Int
            if url.path == "/api/authsvc/v1.0/authz" {
                status = 200
                json = #"{"tokens":{"skypeToken":"acme-chat"},"regionGtms":{"chatService":"https://eu-prod.asyncgw.teams.microsoft.com"}}"#
            } else {
                #expect(url.host == "eu-prod.asyncgw.teams.microsoft.com")
                #expect(request.value(forHTTPHeaderField: "Authentication") == "skypetoken=acme-chat")
                (json, status) = try handler(request)
            }
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        return TeamsNativeChatService(
            profile: profile,
            configuration: GraphClientConfiguration(
                clientID: EntraOAuthConfiguration.microsoftTeamsClientID, tenantID: "acme",
                scopes: EntraOAuthConfiguration.microsoftTeamsScopes, allowSend: writable, includeChannels: channels
            ),
            tokenProvider: CredentialStoreTokenProvider(store: store), transport: transport
        )
    }

    @Test("Paginated native conversations identify groups and channels and skip overlapping and virtual threads")
    func nativeKindsAndPagination() async throws {
        let service = try service { request in
            let url = try #require(request.url)
            #expect(url.path == "/v1/users/ME/conversations")
            if url.query == "page=2" {
                return (#"""
                {"conversations":[
                  {"id":"19:one","threadProperties":{"uniquerosterthread":"true"}},
                  {"id":"19:group@thread.v2","type":"Conversation","members":[
                    {"mri":"8:orgid:ava","displayName":"Ava"},{"mri":"8:orgid:ben","friendlyname":"Ben"},
                    {"id":"8:orgid:cat","displayName":"Cat"}]},
                  {"id":"19:team@thread.tacv2","threadProperties":{"productThreadType":"TeamsChannel","topic":"Sales","groupId":"team-id"}},
                  {"id":"19:meeting_abc@thread.tacv2","threadProperties":{"productThreadType":"Meeting","topic":"Sync"}}
                ],"_metadata":{"backwardLink":"https://eu-prod.asyncgw.teams.microsoft.com/v1/users/ME/conversations?page=2"}}
                """#, 200)
            }
            return (#"""
            {"conversations":[
              {"id":"48:notifications"},
              {"id":"19:one","threadProperties":{"uniquerosterthread":true,"topic":"One"}}
            ],"_metadata":{"backwardLink":"https://eu-prod.asyncgw.teams.microsoft.com/v1/users/ME/conversations?page=2"}}
            """#, 200)
        }
        let all = try await service.listConversations(accountID: service.profile.id, sessionGeneration: SessionGeneration())
        #expect(all.map(\.title) == ["One", "Ben, Cat", "Sales", "Sync"])
        #expect(all.map(\.kind) == [.direct, .group, .channel, .group])
        #expect(all.map(\.teamID) == [nil, nil, "team-id", nil])
    }

    @Test("Sparse rosters resolve peers and previews without opening every chat")
    func sparseRosters() async throws {
        let service = try service { request in
            #expect(request.url?.path == "/v1/users/ME/conversations")
            return (#"""
            {"conversations":[
              {"id":"19:AVA_ben@unq.gbl.spaces","lastMessage":{"id":"21","from":"8:orgid:ava","imdisplayname":"Ava","messagetype":"Text","content":"2 < 3"}},
              {"id":"19:cat_ava@unq.gbl.spaces","lastMessage":{"id":"22","from":"8:orgid:ava","imdisplayname":"Ava"}},
              {"id":"19:meeting_sync@thread.v2","threadProperties":{"topic":"Sync","uniquerosterthread":true},
               "lastMessage":{"id":"23","from":"8:orgid:ben","imdisplayname":"Ben","messagetype":"RichText/Html","content":"<p>Hi &amp; bye!</p>"}},
              {"id":"19:ops@thread.skype","threadProperties":{"displayName":"Ops"},
               "properties":{"consumptionhorizon":"10;10;10"},"lastMessage":{"id":"24","messagetype":"ThreadActivity/AddMember","content":"Join"}},
              {"id":"19:ava_ava@unq.gbl.spaces","lastMessage":{"from":"8:orgid:ava","imdisplayname":"Ava"}}
            ]}
            """#, 200)
        }
        let chats = try await service.listConversations(accountID: service.profile.id, sessionGeneration: SessionGeneration())
        #expect(chats.map(\.kind) == [.direct, .direct, .group, .channel, .direct])
        #expect(chats.map(\.peerID) == [UserID("ben"), UserID("cat"), nil, nil, UserID("ava")])
        #expect(chats.map(\.title) == ["Ben", "Direct Chat", "Sync", "Ops", "Ava"])
        #expect(chats[2].subtitle == "Meeting chat")
        #expect(chats.map(\.preview) == ["You: 2 < 3", nil, "Ben: Hi & bye!", nil, nil])
        #expect(chats.allSatisfy { $0.unreadCount == 0 })
    }

    @Test func fileOnlyMessage() async throws {
        let service = try service { _ in
            (#"{"messages":[{"id":"42","properties":{"files":"[{\"fileName\":\"Notes.pdf\"}]"}}]}"#, 200)
        }
        let profile = await service.profile
        let destination = Destination(accountID: profile.id, sessionGeneration: SessionGeneration(), chatID: ChatID("group"))
        let page = try await service.fetchMessages(for: destination, limit: 10)
        #expect(page.messages.map(\.body) == ["[File] Notes.pdf"])
    }

    @Test("Native reactions display named, hexadecimal and toned emoji and retain the removal key")
    func nativeEmojiKeys() async throws {
        let service = try service { request in
            if request.httpMethod == "GET" {
                return (#"""
                {"messages":[{"id":"40","from":"8:orgid:ben","content":"<img src='https://example.invalid/image'>",
                 "properties":{"emotions":[
                 {"key":"goodluck","mri":"8:orgid:cat"},{"key":"ill","mri":"8:orgid:ava"},
                 {"key":"1f44b_wavinghand","mri":"8:orgid:ava"},{"key":"clap-tone3","mri":"8:orgid:ben"}
                 ]}},{"id":"41","content":"Different alias","properties":{"emotions":[
                 {"key":"hi","mri":"8:orgid:ava"}
                 ]}}]}
                """#, 200)
            }
            #expect(request.httpMethod == "DELETE")
            let payload = try JSONDecoder().decode([String: [String: String]].self, from: #require(request.httpBody))
            #expect(payload["emotions"]?["key"] == "1f44b_wavinghand")
            return ("", 204)
        }
        let profile = await service.profile
        let destination = Destination(accountID: profile.id, sessionGeneration: SessionGeneration(), chatID: ChatID("group"))
        let page = try await service.fetchMessages(for: destination, limit: 10)
        let fetched = try #require(page.messages.first { $0.messageID == MessageID("40") })
        let message = try JSONDecoder().decode(ChatMessage.self, from: JSONEncoder().encode(fetched))
        #expect(message.body == "[Image]")
        #expect(message.reactions.map(\.emoji) == ["🍀", "🤒", "👋", "👏🏽"])
        let updated = try await service.toggleReaction(ToggleReactionCommand(
            destination: destination, messageID: message.messageID, emoji: "👋",
            reactor: ReactionReactor(userID: profile.userID, displayName: profile.userDisplayName), snapshot: message
        ))
        #expect(!updated.hasReaction("👋", from: profile.userID))
    }

    @Test("Chat HTML keeps inline emoji and usable links without loading remote images")
    func chatHTML() {
        let text = GraphChatService.stripHTML(
            #"<p>Hi <img alt='😀' src='https://example.invalid/emoji'> <a href="https://example.test/help">Docs</a></p>"#,
            chat: true
        )
        #expect(text == "Hi 😀 Docs https://example.test/help")
        #expect(GraphChatService.stripHTML("<a href='javascript:bad()'>Safe</a>", chat: true) == "Safe")
        #expect(GraphChatService.stripHTML("<img src='https://example.invalid/a'>") == "")
    }

    @Test("Native @mentions resolve a group roster, escape names, and preserve incoming IDs")
    func nativeMentions() async throws {
        let service = try service { request in
            let url = try #require(request.url)
            switch (request.httpMethod, url.path) {
            case ("GET", "/v1/users/ME/conversations/19:group@thread.v2"):
                return (#"""
                {"id":"19:group@thread.v2","members":[
                  {"id":"8:orgid:ava","displayName":"Ava"},{"id":"8:orgid:ben","displayName":"Ben & Co"},
                  {"id":"8:orgid:ben"},"8:orgid:cat"
                ]}
                """#, 200)
            case ("GET", "/v1/users/ME/conversations/19:group@thread.v2/messages"):
                return (#"""
                {"messages":[{"id":"31","content":"Hello <span itemtype='http://schema.skype.com/Mention' itemid='0'>@Ava</span>",
                 "properties":{"mentions":"[{\"mri\":\"8:orgid:ava\",\"itemid\":0}]"}}]}
                """#, 200)
            case ("POST", "/v1/users/ME/conversations/19:group@thread.v2/messages"):
                let data = try #require(request.httpBody)
                let payload = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
                #expect(payload["messagetype"] as? String == "RichText/Html")
                let body = try #require(payload["content"] as? String)
                #expect(body.contains(#"itemid="0">@Ben &amp; Co</span>"#))
                #expect(body.hasSuffix("&lt;hello&gt;"))
                let properties = try #require(payload["properties"] as? [String: String])
                let raw = try #require(properties["mentions"])
                let entries = try #require(try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [[String: Any]])
                #expect(entries.first?["itemid"] as? Int == 0)
                #expect(entries.first?["displayName"] as? String == "Ben & Co")
                #expect(entries.first?["mri"] as? String == "8:orgid:ben")
                return (#"{"id":"32"}"#, 201)
            default:
                Issue.record("Unexpected native mention request")
                throw URLError(.badURL)
            }
        }
        let destination = Destination(
            accountID: await service.profile.id, sessionGeneration: SessionGeneration(), chatID: ChatID("19:group@thread.v2")
        )
        let roster = try await service.mentionCandidates(for: destination)
        #expect(roster.map(\.userID) == [UserID("ben"), UserID("cat")])
        let draft = SendReplyCommand(destination: destination, body: "@Ben & Co <hello>", mentions: [try #require(roster.first)])
        let sent = try await service.sendReply(draft)
        #expect(sent.mentions == draft.mentions)
        let page = try await service.fetchMessages(for: destination, limit: 20)
        #expect(page.messages.first?.body == "Hello @Ava")
        #expect(page.messages.first?.mentions?.first?.userID == UserID("ava"))
    }

    @Test("Native group and channel sends use decimal client IDs, plain text and the returned server ID")
    func sendMessages() async throws {
        let service = try service { request in
            let url = try #require(request.url)
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            let data = try #require(request.httpBody)
            let payload = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let clientID = try #require(payload["clientmessageid"] as? String)
            #expect(Int64(clientID) != nil)
            #expect(payload["content"] as? String == "2 < 3\nHi!")
            #expect(payload["messagetype"] as? String == "Text")
            #expect(payload["imdisplayname"] as? String == "Ava")
            if url.path == "/v1/users/ME/conversations/19:group@thread.v2/messages" {
                return (#"{"OriginalArrivalTime":1769191432285}"#, 201)
            }
            #expect(url.path == "/v1/users/ME/conversations/19:sales@thread.tacv2;messageid=200/messages")
            return (#"{"id":"301","OriginalArrivalTime":"1769191432300"}"#, 201)
        }
        #expect(!service.isReadOnly)
        let profile = await service.profile
        let group = Destination(accountID: profile.id, sessionGeneration: SessionGeneration(), chatID: ChatID("19:group@thread.v2"))
        let sent = try await service.sendReply(SendReplyCommand(destination: group, body: "2 < 3\nHi!"))
        #expect(sent.key.conversationKey == group.conversationKey)
        #expect(sent.isFromCurrentUser)
        #expect(sent.senderID == profile.userID)
        #expect(sent.messageID == MessageID("1769191432285"))
        #expect(sent.timestamp == Date(timeIntervalSince1970: 1769191432.285))
        let thread = Destination(
            accountID: profile.id, sessionGeneration: SessionGeneration(),
            chatID: ChatID("19:sales@thread.tacv2"), threadRootMessageID: MessageID("200")
        )
        let reply = try await service.sendReply(SendReplyCommand(destination: thread, body: "2 < 3\nHi!"))
        #expect(reply.parentMessageID == thread.threadRootMessageID)
        #expect(reply.messageID == MessageID("301"))
    }

    @Test("Native reactions map both embedded JSON and arrays, with distinct add and remove requests")
    func nativeReactions() async throws {
        let service = try service { request in
            let url = try #require(request.url)
            if request.httpMethod == "GET" {
                #expect(url.query?.contains("supportsMessageProperties") == true)
                return (#"""
                {"messages":[
                  {"id":100,"content":"2 < 3","messagetype":"Text","rootMessageId":"100",
                   "properties":{"emotions":[{"key":"like","users":[{"mri":"8:orgid:ava"},{"mri":"8:orgid:ben","displayName":"Ben"}]}]}},
                  {"id":"200","content":"Reply","properties":{"parentMessageId":"100",
                   "emotions":"[{\"key\":\"heart\",\"mri\":\"8:orgid:ben\"}]"}}
                ]}
                """#, 200)
            }
            #expect(url.path == "/v1/users/ME/conversations/19:group@thread.v2/messages/100/properties")
            #expect(url.query == "name=emotions")
            let data = try #require(request.httpBody)
            let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])
            let emotion = try #require(json["emotions"])
            #expect(emotion["key"] as? String == "like")
            if request.httpMethod == "DELETE" {
                #expect(emotion["value"] == nil)
            } else {
                #expect(request.httpMethod == "PUT")
                #expect(emotion["value"] as? Int64 != nil)
            }
            return ("", 204)
        }
        let profile = await service.profile
        let destination = Destination(accountID: profile.id, sessionGeneration: SessionGeneration(), chatID: ChatID("19:group@thread.v2"))
        let page = try await service.fetchMessages(for: destination, limit: 50)
        let root = try #require(page.messages.first)
        let reply = try #require(page.messages.last)
        #expect(root.body == "2 < 3")
        #expect(root.parentMessageID == nil)
        #expect(root.reactions.first?.count == 2)
        #expect(reply.parentMessageID == root.messageID)
        #expect(reply.hasReaction("❤️", from: UserID("ben")))

        let reactor = ReactionReactor(userID: profile.userID, displayName: profile.userDisplayName)
        let removed = try await service.toggleReaction(ToggleReactionCommand(
            destination: destination, messageID: root.messageID, emoji: "👍", reactor: reactor, snapshot: root
        ))
        #expect(!removed.hasReaction("👍", from: reactor.userID))
        #expect(removed.hasReaction("👍", from: UserID("ben")))
        let added = try await service.toggleReaction(ToggleReactionCommand(
            destination: destination, messageID: root.messageID, emoji: "👍", reactor: reactor, snapshot: removed
        ))
        #expect(added.hasReaction("👍", from: reactor.userID))
        #expect(added.reactions.first?.count == 2)
    }

    @Test("Native writes reject account, message and permission mismatches before transport")
    func rejectMismatches() async throws {
        let blocked: @Sendable (URLRequest) throws -> (String, Int) = { _ in
            Issue.record("No native write should leave the service")
            throw URLError(.badURL)
        }
        let readOnly = try service(writable: false, handler: blocked)
        let writable = try service(channels: false, handler: blocked)
        let profile = await readOnly.profile
        let local = Destination(accountID: profile.id, sessionGeneration: SessionGeneration(), chatID: ChatID("chat"))
        let other = Destination(accountID: AccountID("other"), sessionGeneration: SessionGeneration(), chatID: ChatID("chat"))
        let channel = Destination(accountID: profile.id, sessionGeneration: SessionGeneration(), chatID: ChatID("19:hidden@thread.tacv2"))
        let reactor = ReactionReactor(userID: profile.userID, displayName: "Ava")
        await #expect(throws: ChatServiceError.self) {
            try await readOnly.sendReply(SendReplyCommand(destination: local, body: "No"))
        }
        await #expect(throws: ChatServiceError.self) {
            try await readOnly.toggleReaction(ToggleReactionCommand(
                destination: local, messageID: MessageID("10"), emoji: "👍", reactor: reactor
            ))
        }
        await #expect(throws: ChatServiceError.self) {
            try await writable.sendReply(SendReplyCommand(destination: other, body: "No"))
        }
        await #expect(throws: ChatServiceError.self) {
            try await writable.sendReply(SendReplyCommand(destination: channel, body: "No"))
        }
        let foreign = ChatMessage(
            key: MessageKey(accountID: other.accountID, chatID: local.chatID, messageID: MessageID("10")),
            senderName: "Ben", isFromCurrentUser: false, body: "Foreign", timestamp: Date()
        )
        await #expect(throws: ChatServiceError.self) {
            try await writable.toggleReaction(ToggleReactionCommand(
                destination: local, messageID: foreign.messageID, emoji: "👍", reactor: reactor, snapshot: foreign
            ))
        }
    }
}
