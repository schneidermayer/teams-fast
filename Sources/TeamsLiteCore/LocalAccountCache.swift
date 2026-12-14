import CryptoKit
import Foundation

public struct CacheRetentionPolicy: Equatable, Sendable {
    public let maxMessageAge: TimeInterval
    public let maxMessagesPerChat: Int
    public let maxCacheAge: TimeInterval

    public init(
        maxMessageAge: TimeInterval = 30 * 86_400,
        maxMessagesPerChat: Int = 200,
        maxCacheAge: TimeInterval = 7 * 86_400
    ) {
        self.maxMessageAge = maxMessageAge
        self.maxMessagesPerChat = maxMessagesPerChat
        self.maxCacheAge = maxCacheAge
    }

    public static let `default` = CacheRetentionPolicy()
}

public struct CachedWorkspaceSnapshot: Equatable, Sendable, Codable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let accountID: AccountID
    public let sessionGeneration: SessionGeneration
    public let savedAt: Date
    public let conversations: [Conversation]
    public let messagesByChat: [ChatID: [ChatMessage]]
    public let draftsByChat: [ChatID: DraftState]

    public init(
        schemaVersion: Int = currentSchemaVersion,
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        savedAt: Date,
        conversations: [Conversation],
        messagesByChat: [ChatID: [ChatMessage]],
        draftsByChat: [ChatID: DraftState]
    ) {
        self.schemaVersion = schemaVersion
        self.accountID = accountID
        self.sessionGeneration = sessionGeneration
        self.savedAt = savedAt
        self.conversations = conversations
        self.messagesByChat = messagesByChat
        self.draftsByChat = draftsByChat
    }
}

public protocol AccountCacheStore: Sendable {
    func save(_ snapshot: CachedWorkspaceSnapshot) throws
    func load(for accountID: AccountID, expectedGeneration: SessionGeneration) throws -> CachedWorkspaceSnapshot?
    func delete(for accountID: AccountID) throws
}

public final class FileAccountCacheStore: AccountCacheStore, Sendable {
    public let baseDirectory: URL
    public let retentionPolicy: CacheRetentionPolicy
    private let now: @Sendable () -> Date

    public init(
        baseDirectory: URL,
        retentionPolicy: CacheRetentionPolicy = .default,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.baseDirectory = baseDirectory
        self.retentionPolicy = retentionPolicy
        self.now = now
    }

    public static func defaultApplicationSupportDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport.appendingPathComponent("teams-lite", isDirectory: true)
    }

    public func accountDirectory(for accountID: AccountID) -> URL {
        let digest = SHA256.hash(data: Data(accountID.rawValue.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return baseDirectory
            .appendingPathComponent("accounts", isDirectory: true)
            .appendingPathComponent(hex, isDirectory: true)
    }

    public func snapshotFileURL(for accountID: AccountID) -> URL {
        accountDirectory(for: accountID).appendingPathComponent("workspace.json", isDirectory: false)
    }

    public func save(_ snapshot: CachedWorkspaceSnapshot) throws {
        let currentDate = now()
        let pruned = prune(snapshot: snapshot, asOf: currentDate)

        let dir = accountDirectory(for: snapshot.accountID)
        let fm = FileManager.default
        try fm.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(pruned)

        let tempURL = dir.appendingPathComponent("workspace-\(UUID().uuidString).tmp", isDirectory: false)
        try data.write(to: tempURL, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempURL.path)

        let targetURL = snapshotFileURL(for: snapshot.accountID)
        if fm.fileExists(atPath: targetURL.path) {
            _ = try fm.replaceItemAt(targetURL, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: targetURL)
        }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: targetURL.path)
    }

    public func load(
        for accountID: AccountID,
        expectedGeneration: SessionGeneration
    ) throws -> CachedWorkspaceSnapshot? {
        let fileURL = snapshotFileURL(for: accountID)
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else {
            return nil
        }

        let data = try Data(contentsOf: fileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(CachedWorkspaceSnapshot.self, from: data)

        guard decoded.schemaVersion == CachedWorkspaceSnapshot.currentSchemaVersion,
              decoded.accountID == accountID,
              decoded.sessionGeneration == expectedGeneration
        else {
            try? delete(for: accountID)
            return nil
        }

        let currentDate = now()
        if currentDate.timeIntervalSince(decoded.savedAt) > retentionPolicy.maxCacheAge {
            try? delete(for: accountID)
            return nil
        }

        return prune(snapshot: decoded, asOf: currentDate)
    }

    public func delete(for accountID: AccountID) throws {
        let dir = accountDirectory(for: accountID)
        let fm = FileManager.default
        if fm.fileExists(atPath: dir.path) {
            try fm.removeItem(at: dir)
        }
    }

    // MARK: - Private

    private func prune(snapshot: CachedWorkspaceSnapshot, asOf currentDate: Date) -> CachedWorkspaceSnapshot {
        let cutoff = currentDate.addingTimeInterval(-retentionPolicy.maxMessageAge)
        let maxPerChat = max(0, retentionPolicy.maxMessagesPerChat)

        var prunedMessages: [ChatID: [ChatMessage]] = [:]
        prunedMessages.reserveCapacity(snapshot.messagesByChat.count)

        for (chatID, messages) in snapshot.messagesByChat {
            let scoped = messages.filter {
                $0.key.accountID == snapshot.accountID && $0.timestamp >= cutoff
            }
            if scoped.count > maxPerChat {
                prunedMessages[chatID] = Array(scoped.suffix(maxPerChat))
            } else {
                prunedMessages[chatID] = scoped
            }
        }

        let scopedConversations = snapshot.conversations.filter { $0.key.accountID == snapshot.accountID }
        return CachedWorkspaceSnapshot(
            schemaVersion: CachedWorkspaceSnapshot.currentSchemaVersion,
            accountID: snapshot.accountID,
            sessionGeneration: snapshot.sessionGeneration,
            savedAt: snapshot.savedAt,
            conversations: scopedConversations,
            messagesByChat: prunedMessages,
            draftsByChat: snapshot.draftsByChat
        )
    }
}
