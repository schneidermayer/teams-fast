import Foundation
import Testing
import TeamsLiteCore

struct GraphLiveContractTests {
    @Test("Graph profile, chat previews and history",
          .enabled(if: ProcessInfo.processInfo.environment["TEAMS_LITE_LIVE_GRAPH"] == "1"))
    func readOnlyGraph() async {
        let env = ProcessInfo.processInfo.environment
        guard let token = env["TEAMS_LITE_TEST_GRAPH_TOKEN"], !token.isEmpty, !token.contains(where: \.isWhitespace),
              let expectedID = UUID(uuidString: env["TEAMS_LITE_TEST_USER_ID"] ?? "") else {
            Issue.record("Supply a delegated test token and the test user's Entra object ID.")
            return
        }

        let transport = GraphReads()
        var step = "profile"
        do {
            let user = try await EntraOAuthClient(transport: transport).fetchVerifiedUserProfile(accessToken: token)
            guard UUID(uuidString: user.id) == expectedID else {
                Issue.record("The token belongs to a different account. No chats were requested.")
                return
            }
            let profile = AccountProfile(
                id: .generate(), displayName: "Test", userDisplayName: user.displayName,
                userID: UserID(user.id), tenantID: TenantID("test"), tenantName: "Test", badgeTone: .pine
            )
            let store = InMemoryCredentialStore()
            try store.save(StoredAccountCredentials(
                accountID: profile.id, tenantID: profile.tenantID, userID: profile.userID, accessToken: token
            ))
            let graph = GraphChatService(
                profile: profile, configuration: .init(clientID: "test", tenantID: "test"),
                tokenProvider: CredentialStoreTokenProvider(store: store), transport: transport
            )
            step = "chat list"
            let generation = SessionGeneration()
            let chats = try await graph.listConversations(accountID: profile.id, sessionGeneration: generation)
            guard let chat = chats.first(where: { !$0.participants.isEmpty && $0.preview != nil }) else {
                Issue.record("Expected a test chat with members and a text preview.")
                return
            }
            step = "history"
            let destination = Destination(accountID: profile.id, sessionGeneration: generation, chatID: chat.chatID)
            let page = try await graph.fetchMessages(for: destination, limit: 10)
            guard chat.key == destination.conversationKey, page.conversationKey == chat.key, !page.messages.isEmpty,
                  page.messages.allSatisfy({ $0.key.conversationKey == chat.key }) else {
                Issue.record("Expected text messages in the selected test chat.")
                return
            }
        } catch {
            // Graph errors can include account details and response bodies.
            Issue.record("Graph contract failed at \(step).")
        }
    }
}

private final class GraphReads: NSObject, HTTPTransport, URLSessionTaskDelegate {
    private let session = URLSession(configuration: .ephemeral)

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard request.httpMethod == "GET", let url = request.url, url.scheme == "https",
              url.host == "graph.microsoft.com", url.port == nil, url.user == nil, url.password == nil else {
            throw URLError(.unsupportedURL)
        }
        let (data, response) = try await session.data(for: request, delegate: self)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}
