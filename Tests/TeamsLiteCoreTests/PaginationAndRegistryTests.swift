import Foundation
import os
import Testing
@testable import TeamsLiteCore

@Suite("Message Pagination, Account Registry Persistence, and Reconnect")
struct PaginationAndRegistryTests {
    @Test("loadOlderMessages prepends earlier pages chronologically, deduplicates, and updates hasMore")
    @MainActor
    func workspacePaginationLoadsOlderHistory() async throws {
        let pair = DemoFixtures.makeBenchmarkPair(conversationsPerAccount: 1, messagesPerConversation: 260)
        let (coordinator, _) = AppCoordinator.makeCoordinator(from: [pair.cedar])
        await coordinator.loadAll()

        let workspace = try #require(coordinator.orderedWorkspaces.first)
        let chatID = try #require(workspace.conversations.first?.chatID)

        #expect(workspace.messages(for: chatID).count == 200)
        #expect(workspace.hasMoreMessages(for: chatID) == true)

        await workspace.loadOlderMessages(for: chatID)
        #expect(workspace.messages(for: chatID).count == 250)
        #expect(workspace.hasMoreMessages(for: chatID) == true)

        await workspace.loadOlderMessages(for: chatID)
        #expect(workspace.messages(for: chatID).count == 260)
        #expect(workspace.hasMoreMessages(for: chatID) == false)

        let loaded = workspace.messages(for: chatID)
        let uniqueIDs = Set(loaded.map(\.messageID))
        #expect(uniqueIDs.count == 260)
        for idx in 1..<loaded.count {
            #expect(loaded[idx - 1].timestamp <= loaded[idx].timestamp)
        }
    }

    @Test("FileAccountRegistryStore persists records with 0700/0600 permissions, restores offline from cache, and cleans up on removal")
    @MainActor
    func persistedAccountRestoreAndFullCleanupOnRemoval() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let credStore = InMemoryCredentialStore()
        let cacheStore = FileAccountCacheStore(baseDirectory: tempDir, now: { DemoFixtures.baseDate })
        let registry = FileAccountRegistryStore(baseDirectory: tempDir)

        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            let json: String
            if url.path.hasSuffix("/me/chats") {
                json = """
                {
                  "value": [
                    {
                      "id": "chat-live-1",
                      "topic": "Engineering",
                      "chatType": "group",
                      "lastUpdatedDateTime": "2026-12-14T10:00:00Z"
                    }
                  ]
                }
                """
            } else {
                json = """
                {
                  "value": [
                    {
                      "id": "live-m1",
                      "createdDateTime": "2026-12-14T09:55:00Z",
                      "from": { "user": { "id": "u-peer", "displayName": "Peer" } },
                      "body": { "contentType": "text", "content": "Persisted live message" }
                    }
                  ]
                }
                """
            }
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }

        let accountID = AccountID("acct-live-persist")
        let profile = AccountProfile(
            id: accountID,
            displayName: "Fabrikam",
            userDisplayName: "Mina Patel",
            userID: UserID("u-mina-live"),
            tenantID: TenantID("t-fabrikam"),
            tenantName: "Fabrikam",
            badgeTone: .amber
        )
        let config = GraphClientConfiguration(clientID: "client-fab", tenantID: "t-fabrikam", scopes: ["Chat.Read"], allowSend: false)
        let creds = StoredAccountCredentials(
            accountID: accountID,
            tenantID: profile.tenantID,
            userID: profile.userID,
            accessToken: "secret-access-token-xyz",
            refreshToken: "secret-refresh-token-xyz"
        )

        let coordinator1 = AppCoordinator(
            credentialStore: credStore,
            cacheStore: cacheStore,
            accountRegistry: registry
        )
        let ws1 = try coordinator1.connectGraphAccount(
            profile: profile,
            configuration: config,
            credentials: creds,
            transport: transport
        )
        await ws1.loadInitial()
        #expect(ws1.messages(for: ChatID("chat-live-1")).first?.body == "Persisted live message")

        let dirAttrs = try FileManager.default.attributesOfItem(atPath: tempDir.path)
        let fileAttrs = try FileManager.default.attributesOfItem(atPath: registry.registryFileURL.path)
        #expect((dirAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o700)
        #expect((fileAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        let rawRegistryText = try String(contentsOf: registry.registryFileURL, encoding: .utf8)
        #expect(!rawRegistryText.contains("secret-access-token-xyz"))
        #expect(!rawRegistryText.contains("secret-refresh-token-xyz"))

        // Simulate a fresh launch with the same stores.
        let requestCountBeforeRestore = transport.recordedRequests().count
        let coordinator2 = AppCoordinator(
            credentialStore: credStore,
            cacheStore: cacheStore,
            accountRegistry: registry
        )
        let restored = coordinator2.restorePersistedAccounts(transport: transport)
        #expect(restored.count == 1)
        #expect(transport.recordedRequests().count == requestCountBeforeRestore)
        let restoredWS = try #require(restored.first)
        #expect(restoredWS.conversations.first?.title == "Engineering")
        #expect(restoredWS.messages(for: ChatID("chat-live-1")).first?.body == "Persisted live message")

        coordinator2.removeAccount(accountID)
        #expect(try registry.loadAll().isEmpty)
        #expect(try credStore.load(for: accountID) == nil)
        #expect(!FileManager.default.fileExists(atPath: cacheStore.accountDirectory(for: accountID).path))
    }

    @Test("reconnectAccount refreshes a live Graph workspace after a transient failure")
    @MainActor
    func reconnectAccountRefreshesLiveWorkspace() async throws {
        let credStore = InMemoryCredentialStore()
        let attempt = OSAllocatedUnfairLock<Int>(initialState: 0)
        let transport = MockHTTPTransport { request in
            let current = attempt.withLock { value -> Int in
                value += 1
                return value
            }
            let url = try #require(request.url)
            if current == 1 {
                return (Data(), HTTPURLResponse(url: url, statusCode: 503, httpVersion: nil, headerFields: ["Retry-After": "10"])!)
            }
            let json: String
            if url.path.hasSuffix("/me/chats") {
                json = """
                { "value": [{ "id": "chat-rec", "topic": "Recovered", "chatType": "group" }] }
                """
            } else {
                json = """
                { "value": [] }
                """
            }
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }

        let accountID = AccountID("acct-live-rec")
        let profile = AccountProfile(
            id: accountID,
            displayName: "RecoveryOrg",
            userDisplayName: "Mina",
            userID: UserID("u-rec"),
            tenantID: TenantID("t-rec"),
            tenantName: "RecoveryOrg",
            badgeTone: .cobalt
        )
        let config = GraphClientConfiguration(clientID: "c-rec", tenantID: "t-rec")
        let creds = StoredAccountCredentials(accountID: accountID, tenantID: profile.tenantID, userID: profile.userID, accessToken: "tok-rec")

        let coordinator = AppCoordinator(credentialStore: credStore)
        let workspace = try coordinator.connectGraphAccount(profile: profile, configuration: config, credentials: creds, transport: transport)
        await workspace.loadInitial()
        #expect(!workspace.connectionState.isConnected)

        await coordinator.reconnectAccount(accountID)
        #expect(workspace.connectionState.isConnected)
        #expect(workspace.conversations.first?.title == "Recovered")
    }
}
