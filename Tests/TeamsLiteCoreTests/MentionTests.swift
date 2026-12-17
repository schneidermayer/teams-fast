import Foundation
import Testing
@testable import TeamsLiteCore

@Suite("Mentions")
struct MentionTests {
    @Test("Editing drafts preserves the intended person even for duplicate names")
    func editedDraft() throws {
        #expect(DraftState(text: "a@example.com").mentionQuery == nil)
        var draft = DraftState(text: "👋 @Jo")
        #expect(draft.mentionQuery == "Jo")
        draft.insert(Mention(userID: UserID("one"), displayName: "Jo"))
        draft.edit(draft.text + "& @")
        draft.insert(Mention(userID: UserID("two"), displayName: "Jo"))
        draft.edit(String(draft.text.dropLast()))
        #expect(draft.mentionQuery == nil)
        draft.edit(draft.text + " ")
        draft.edit("Hi " + draft.text)
        draft = try JSONDecoder().decode(DraftState.self, from: JSONEncoder().encode(draft))
        #expect(draft.mentions?.htmlBody(draft.text) == #"Hi 👋 <at id="0">Jo</at> &amp; <at id="1">Jo</at> "#)
        draft.edit("Hi 👋 @Joe & @Jo ")
        #expect(draft.mentions?.map(\.userID) == [UserID("two")])
        #expect(draft.mentions?.htmlBody(draft.text) == #"Hi 👋 @Joe &amp; <at id="0">Jo</at> "#)
    }

    @Test("Only selected members are mentioned and failed sends retain their identity")
    @MainActor
    func sendAndRetry() async throws {
        let (app, _) = AppCoordinator.makeDemoCoordinator()
        await app.loadAll()
        let cedar = app.orderedWorkspaces[0], harbor = app.orderedWorkspaces[1]
        let chat = ChatID("general")
        let members = try await cedar.mentionCandidates(in: chat)
        let person = try #require(members.first)
        cedar.setDraftText("@", for: chat)
        cedar.insertMention(person, in: chat)
        harbor.setDraftText("@", for: chat)
        harbor.insertMention(person, in: chat)
        #expect(harbor.draft(for: chat).text == "@")
        await app.failNextSendOnceInSelectedAccount()
        #expect(await cedar.sendDraft(for: chat)?.value == false)
        #expect(cedar.draft(for: chat).mentions?.first?.userID == person.userID)
        #expect(await cedar.sendDraft(for: chat)?.value == true)
        #expect(cedar.messages(for: chat).last?.mentions?.first?.userID == person.userID)
        #expect(cedar.mentionsOfMe.map(\.messageID) == [MessageID("m1-r2")])
        #expect(harbor.mentionsOfMe.isEmpty)
    }

    @Test("Graph channel mentions keep the user's ID, HTML, and thread destination")
    @MainActor
    func graphMentions() async throws {
        let profile = DemoFixtures.makeDemoPair().cedar.profile
        let store = InMemoryCredentialStore()
        try store.save(StoredAccountCredentials(
            accountID: profile.id, tenantID: profile.tenantID, userID: profile.userID, accessToken: "test"
        ))
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            let json: String
            switch (request.httpMethod, url.path) {
            case ("GET", "/v1.0/me/joinedTeams"):
                json = #"{"value":[{"id":"t","displayName":"Team"}]}"#
            case ("GET", "/v1.0/teams/t/channels"):
                json = #"{"value":[{"id":"general","displayName":"General"}]}"#
            case ("GET", "/v1.0/teams/t/channels/general/messages"):
                json = """
                {"value":[{"id":"m","body":{"contentType":"html","content":"Hello <at id='0'>Me</at>"},
                "from":{"user":{"id":"p","displayName":"A & B"}},
                "mentions":[{"id":0,"mentionText":"Me","mentioned":{"user":{"id":"\(profile.userID.rawValue.uppercased())"}}}]}]}
                """
            case ("GET", "/v1.0/teams/t/channels/general/members"):
                json = """
                {"value":[{"userId":"p","displayName":"A & B"},{"userId":"p","displayName":"A & B"},
                {"userId":"\(profile.userID.rawValue)","displayName":"Me"}]}
                """
            case ("POST", "/v1.0/teams/t/channels/general/messages/m/replies"):
                let data = try #require(request.httpBody)
                let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
                let html = body["body"] as? [String: String]
                #expect(html?["contentType"] == "html")
                #expect(html?["content"] == #"&lt;hi&gt; <at id="0">A &amp; B</at> "#)
                let mentions = try #require(body["mentions"] as? [[String: Any]])
                let identity = mentions.first?["mentioned"] as? [String: [String: String]]
                #expect(identity?["user"]?["id"] == "p")
                #expect(mentions.first?["id"] as? Int == 0)
                json = #"{"id":"reply"}"#
            default:
                Issue.record("Unexpected request to \(url.path)")
                throw URLError(.badURL)
            }
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let service = GraphChatService(
            profile: profile, configuration: GraphClientConfiguration(
                clientID: "test", tenantID: "test", scopes: ["ChannelMessage.Read.All", "ChannelMessage.Send"], allowSend: true
            ),
            tokenProvider: CredentialStoreTokenProvider(store: store), transport: transport
        )
        let app = AppCoordinator()
        let workspace = app.addAccount(profile: profile, service: service)
        await workspace.loadChannels()
        let chat = try #require(workspace.selectedChatID)
        #expect(workspace.mentionsOfMe.map(\.body) == ["Hello @Me"])
        let roster = try await workspace.mentionCandidates(in: chat)
        #expect(roster.map(\.userID) == [UserID("p")])
        #expect(try await workspace.mentionCandidates(in: chat) == roster)
        #expect(transport.recordedRequests().filter { $0.url?.lastPathComponent == "members" }.count == 1)
        workspace.setDraftText("<hi> @", for: chat)
        workspace.insertMention(try #require(roster.first), in: chat)
        workspace.setReplyingTo(MessageID("m"), for: chat)
        #expect(await workspace.sendDraft(for: chat)?.value == true)
        #expect(workspace.messages(for: chat).last?.parentMessageID == MessageID("m"))
    }
}
