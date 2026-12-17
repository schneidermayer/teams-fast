import Foundation
import Testing
@testable import TeamsLiteCore

@Suite("Mark all as read")
@MainActor
struct MarkAllReadTests {
    @Test("Clears only this account’s chat badges, scroll indicators and alerts")
    func localRead() async throws {
        let (app, _) = AppCoordinator.makeDemoCoordinator(sameTenant: true)
        await app.loadAll()
        let cedar = try #require(app.selectedWorkspace)
        let harbor = try #require(app.orderedWorkspaces.last)
        let direct = try #require(cedar.selectedChatID)
        let anchor = ScrollAnchor(offsetFromBottom: 90, isPinnedToBottom: false)
        cedar.setScrollAnchor(anchor, for: direct)
        cedar.setDraftText("In progress", for: direct)
        let general = ChatID("general")
        receive(cedar, in: direct)
        receive(cedar, in: general)
        receive(harbor, in: general)
        let otherUnread = harbor.totalUnreadCount
        let mail = cedar.totalUnreadMailCount
        #expect(cedar.unseenBelowCount(for: direct) == 1)
        #expect(app.alerts.count == 2)

        cedar.markAllRead()
        #expect(!cedar.hasUnreadConversations)
        #expect(cedar.totalUnreadCount == 0)
        #expect(cedar.unseenBelowCount(for: direct) == 0)
        #expect(cedar.conversation(for: general)?.lastReadMessageID == MessageID("new"))
        #expect(cedar.scrollAnchorsByChat[direct] == anchor)
        #expect(cedar.selectedChatID == direct)
        #expect(cedar.draft(for: direct).text == "In progress")
        #expect(cedar.totalUnreadMailCount == mail)
        #expect(harbor.totalUnreadCount == otherUnread)
        #expect(app.alerts.map(\.destination.accountID) == [harbor.accountID])
        await cedar.reconnect()
        #expect(!cedar.hasUnreadConversations)
        receive(cedar, in: general, id: "later")
        #expect(cedar.totalUnreadCount == 1)
        #expect(cedar.hasUnreadConversations)
    }

    @Test("Unopened chats stay read through a cache restore until new activity, with no writes in read-only mode")
    func cacheRestore() async throws {
        let directory = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = FileAccountCacheStore(baseDirectory: directory)
        let first = try makeWorkspace(cache: cache)
        await first.workspace.reconnect()
        #expect(first.workspace.totalUnreadCount == 1)
        first.workspace.markAllRead()
        #expect(first.workspace.messagesByChat.isEmpty)
        #expect(first.transport.recordedRequests().count == 1)

        let restored = try makeWorkspace(cache: cache)
        restored.workspace.hydrateFromCacheOnly()
        #expect(restored.workspace.conversations.count == 1)
        #expect(!restored.workspace.hasUnreadConversations)
        await restored.workspace.reconnect()
        #expect(!restored.workspace.hasUnreadConversations)

        let newer = try makeWorkspace(cache: cache, time: "10:30:00.456")
        newer.workspace.hydrateFromCacheOnly()
        await newer.workspace.reconnect()
        #expect(newer.workspace.totalUnreadCount == 1)
    }

    @Test("Explicit reads use only this chat and delegated identity, with no history fetch or duplicate write")
    func sync() async throws {
        let (workspace, transport) = try makeWorkspace(editable: true)
        let graph = try #require(workspace.service as? GraphChatService)
        for (account, chat) in [(AccountID("other"), "chat"), (workspace.accountID, "graph-channel/team/chat")] {
            await #expect(throws: ChatServiceError.self) {
                try await graph.markChatRead(Destination(accountID: account, sessionGeneration: SessionGeneration(), chatID: ChatID(chat)))
            }
        }
        await workspace.reconnect()
        workspace.markAllRead()
        workspace.markAllRead()
        let task = try #require(workspace.activeTasks.values.first)
        #expect(await task.value)
        let requests = transport.recordedRequests()
        #expect(requests.count == 2)
        let request = try #require(requests.last)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/v1.0/chats/chat/markChatReadForUser")
        let body = try JSONDecoder().decode([String: [String: String]].self, from: #require(request.httpBody))
        #expect(body["user"] == ["tenantId": workspace.profile.tenantID.rawValue, "id": workspace.profile.userID.rawValue])
    }

    @Test("Local reads survive a failed sync, and signing out cancels queued writes")
    func syncFailure() async throws {
        let (workspace, transport) = try makeWorkspace(editable: true, status: 429)
        await workspace.reconnect()
        workspace.markAllRead()
        let task = try #require(workspace.activeTasks.values.first)
        #expect(await task.value == false)
        #expect(workspace.totalUnreadCount == 0)
        #expect(workspace.lastErrorMessage?.contains("locally") == true)
        receive(workspace, in: ChatID("chat"))
        workspace.markAllRead()
        let cancelled = try #require(workspace.activeTasks.values.first)
        workspace.signOut()
        #expect(await cancelled.value == false)
        #expect(transport.recordedRequests().count == 2)
    }

    private func receive(_ workspace: AccountWorkspace, in chat: ChatID, id: String = "new") {
        let message = ChatMessage(
            key: MessageKey(accountID: workspace.accountID, chatID: chat, messageID: MessageID(id)),
            senderName: "Sam", isFromCurrentUser: false, body: "Hi", timestamp: Date()
        )
        workspace.handleEvent(ChatEvent(
            eventID: EventID(id), accountID: workspace.accountID, sessionGeneration: workspace.sessionGeneration,
            chatID: chat, payload: .messageReceived(message)
        ))
    }

    private func makeWorkspace(
        cache: FileAccountCacheStore? = nil, time: String = "10:30:00.123", editable: Bool = false, status: Int = 204
    ) throws -> (workspace: AccountWorkspace, transport: MockHTTPTransport) {
        let profile = DemoFixtures.makeDemoPair().cedar.profile
        let store = InMemoryCredentialStore()
        try store.save(StoredAccountCredentials(
            accountID: profile.id, tenantID: profile.tenantID, userID: profile.userID, accessToken: "test"
        ))
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            let json = """
                {"value":[{"id":"chat","lastUpdatedDateTime":"2026-12-17T\(time)Z",
                "viewpoint":{"lastMessageReadDateTime":"2026-12-17T08:00:00Z"}}]}
                """
            let code = request.httpMethod == "POST" ? status : 200
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!)
        }
        let graph = GraphChatService(
            profile: profile,
            configuration: GraphClientConfiguration(
                clientID: "client", tenantID: profile.tenantID.rawValue, scopes: ["Chat.ReadWrite"], allowSend: editable
            ),
            tokenProvider: CredentialStoreTokenProvider(store: store), transport: transport
        )
        return (AppCoordinator(cacheStore: cache).addAccount(profile: profile, service: graph), transport)
    }
}
