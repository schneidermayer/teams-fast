import Foundation
import Testing
@testable import TeamsLiteCore

@Suite("Per-Account Local Cache: Isolation, Retention, and Deletion")
struct AccountCacheTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("teams-lite-cache-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Colliding general/m1 accounts store isolated caches with 0700/0600 permissions")
    func cacheIsolationAndPermissions() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let now = DemoFixtures.baseDate
        let store = FileAccountCacheStore(baseDirectory: tempDir, now: { now })
        let pair = DemoFixtures.makeDemoPair(sameTenant: true)

        let cedarSnap = CachedWorkspaceSnapshot(
            accountID: pair.cedar.profile.id,
            sessionGeneration: SessionGeneration(1),
            savedAt: now,
            conversations: pair.cedar.conversations,
            messagesByChat: pair.cedar.messagesByChat,
            draftsByChat: [ChatID("general"): DraftState(text: "Cedar cached draft")]
        )
        let harborSnap = CachedWorkspaceSnapshot(
            accountID: pair.harbor.profile.id,
            sessionGeneration: SessionGeneration(1),
            savedAt: now,
            conversations: pair.harbor.conversations,
            messagesByChat: pair.harbor.messagesByChat,
            draftsByChat: [ChatID("general"): DraftState(text: "Harbor cached draft")]
        )

        try store.save(cedarSnap)
        try store.save(harborSnap)

        let loadedCedar = try #require(try store.load(for: pair.cedar.profile.id, expectedGeneration: SessionGeneration(1)))
        let loadedHarbor = try #require(try store.load(for: pair.harbor.profile.id, expectedGeneration: SessionGeneration(1)))

        let cedarM1 = try #require(loadedCedar.messagesByChat[ChatID("general")]?.first(where: { $0.messageID == MessageID("m1") }))
        let harborM1 = try #require(loadedHarbor.messagesByChat[ChatID("general")]?.first(where: { $0.messageID == MessageID("m1") }))

        #expect(cedarM1.body.contains("[Cedar]"))
        #expect(harborM1.body.contains("[Harbor]"))
        #expect(loadedCedar.draftsByChat[ChatID("general")]?.text == "Cedar cached draft")
        #expect(loadedHarbor.draftsByChat[ChatID("general")]?.text == "Harbor cached draft")

        // Verify POSIX permissions on account dir (0700) and file (0600).
        let dirAttrs = try FileManager.default.attributesOfItem(atPath: store.accountDirectory(for: pair.cedar.profile.id).path)
        let fileAttrs = try FileManager.default.attributesOfItem(atPath: store.snapshotFileURL(for: pair.cedar.profile.id).path)
        let dirPerms = (dirAttrs[.posixPermissions] as? NSNumber)?.intValue
        let filePerms = (fileAttrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(dirPerms == 0o700)
        #expect(filePerms == 0o600)
    }

    @Test("Retention policy prunes old messages, caps per-chat count, and expires stale snapshots")
    func cacheRetentionPruningAndExpiration() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let anchorDate = DemoFixtures.baseDate
        let policy = CacheRetentionPolicy(
            maxMessageAge: 3600,     // 1 hour
            maxMessagesPerChat: 2,
            maxCacheAge: 7200        // 2 hours
        )
        let store = FileAccountCacheStore(baseDirectory: tempDir, retentionPolicy: policy, now: { anchorDate })

        let accountID = AccountID("acct-retention")
        let chatID = ChatID("general")
        let messages: [ChatMessage] = [
            ChatMessage(
                key: MessageKey(accountID: accountID, chatID: chatID, messageID: MessageID("old")),
                senderName: "A",
                isFromCurrentUser: false,
                body: "Expired message",
                timestamp: anchorDate.addingTimeInterval(-7200)
            ),
            ChatMessage(
                key: MessageKey(accountID: accountID, chatID: chatID, messageID: MessageID("k1")),
                senderName: "A",
                isFromCurrentUser: false,
                body: "Recent 1",
                timestamp: anchorDate.addingTimeInterval(-900)
            ),
            ChatMessage(
                key: MessageKey(accountID: accountID, chatID: chatID, messageID: MessageID("k2")),
                senderName: "A",
                isFromCurrentUser: false,
                body: "Recent 2",
                timestamp: anchorDate.addingTimeInterval(-600)
            ),
            ChatMessage(
                key: MessageKey(accountID: accountID, chatID: chatID, messageID: MessageID("k3")),
                senderName: "A",
                isFromCurrentUser: false,
                body: "Recent 3",
                timestamp: anchorDate.addingTimeInterval(-300)
            ),
        ]

        let snapshot = CachedWorkspaceSnapshot(
            accountID: accountID,
            sessionGeneration: SessionGeneration(1),
            savedAt: anchorDate,
            conversations: [],
            messagesByChat: [chatID: messages],
            draftsByChat: [:]
        )
        try store.save(snapshot)

        let loaded = try #require(try store.load(for: accountID, expectedGeneration: SessionGeneration(1)))
        let keptIDs = loaded.messagesByChat[chatID]?.map(\.messageID.rawValue)
        #expect(keptIDs == ["k2", "k3"])

        // Advance clock past maxCacheAge -> cache must expire and be deleted.
        let futureStore = FileAccountCacheStore(
            baseDirectory: tempDir,
            retentionPolicy: policy,
            now: { anchorDate.addingTimeInterval(10_000) }
        )
        #expect(try futureStore.load(for: accountID, expectedGeneration: SessionGeneration(1)) == nil)
        #expect(!FileManager.default.fileExists(atPath: futureStore.accountDirectory(for: accountID).path))
    }

    @Test("Removing an account deletes only that account's cache and prevents stale generation resurrection")
    @MainActor
    func removalDeletesAccountCacheWithoutAffectingOtherAccount() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = FileAccountCacheStore(baseDirectory: tempDir)
        let (coordinator, _) = AppCoordinator.makeDemoCoordinator(sameTenant: false, cacheStore: store)
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let harbor = try #require(coordinator.orderedWorkspaces.last)

        #expect(FileManager.default.fileExists(atPath: store.snapshotFileURL(for: cedar.accountID).path))
        #expect(FileManager.default.fileExists(atPath: store.snapshotFileURL(for: harbor.accountID).path))

        let cedarGen1 = cedar.sessionGeneration
        coordinator.removeAccount(cedar.accountID)

        // Cedar's cache directory is gone; Harbor's cache remains intact.
        #expect(!FileManager.default.fileExists(atPath: store.accountDirectory(for: cedar.accountID).path))
        #expect(FileManager.default.fileExists(atPath: store.snapshotFileURL(for: harbor.accountID).path))
        #expect(try store.load(for: cedar.accountID, expectedGeneration: cedarGen1) == nil)
        #expect(try store.load(for: harbor.accountID, expectedGeneration: harbor.sessionGeneration) != nil)
    }
}
