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
    public let favoriteChatIDs: Set<ChatID>
    public let draftsByChat: [ChatID: DraftState]
    public let calendarEvents: [CalendarEvent]
    public let mailFolders: [MailFolder]
    public let mailByFolder: [MailFolderID: [MailMessage]]

    public init(
        schemaVersion: Int = currentSchemaVersion,
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        savedAt: Date,
        conversations: [Conversation],
        messagesByChat: [ChatID: [ChatMessage]],
        draftsByChat: [ChatID: DraftState],
        favoriteChatIDs: Set<ChatID> = [],
        calendarEvents: [CalendarEvent] = [],
        mailFolders: [MailFolder] = [],
        mailByFolder: [MailFolderID: [MailMessage]] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.accountID = accountID
        self.sessionGeneration = sessionGeneration
        self.savedAt = savedAt
        self.conversations = conversations
        self.messagesByChat = messagesByChat
        self.favoriteChatIDs = favoriteChatIDs
        self.draftsByChat = draftsByChat
        self.calendarEvents = calendarEvents
        self.mailFolders = mailFolders
        self.mailByFolder = mailByFolder
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        accountID = try c.decode(AccountID.self, forKey: .accountID)
        sessionGeneration = try c.decode(SessionGeneration.self, forKey: .sessionGeneration)
        savedAt = try c.decode(Date.self, forKey: .savedAt)
        conversations = try c.decode([Conversation].self, forKey: .conversations)
        messagesByChat = try c.decode([ChatID: [ChatMessage]].self, forKey: .messagesByChat)
        favoriteChatIDs = try c.decodeIfPresent(Set<ChatID>.self, forKey: .favoriteChatIDs) ?? []
        draftsByChat = try c.decode([ChatID: DraftState].self, forKey: .draftsByChat)
        calendarEvents = try c.decodeIfPresent([CalendarEvent].self, forKey: .calendarEvents) ?? []
        mailFolders = try c.decodeIfPresent([MailFolder].self, forKey: .mailFolders) ?? []
        mailByFolder = try c.decodeIfPresent([MailFolderID: [MailMessage]].self, forKey: .mailByFolder) ?? [:]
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

    public static func defaultApplicationSupportDirectory(
        in appSupport: URL? = nil,
        fileManager: FileManager = .default
    ) -> URL {
        let base = appSupport
            ?? fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let target = base.appendingPathComponent("teams-fast", isDirectory: true)
        let legacy = base.appendingPathComponent("teams-lite", isDirectory: true)
        if !fileManager.fileExists(atPath: target.path), fileManager.fileExists(atPath: legacy.path) {
            try? fileManager.moveItem(at: legacy, to: target)
        }
        return target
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
        let pruned = prune(snapshot: snapshot, asOf: now())
        try AccountFile.save(pruned, to: snapshotFileURL(for: snapshot.accountID))
    }

    public func load(
        for accountID: AccountID,
        expectedGeneration: SessionGeneration
    ) throws -> CachedWorkspaceSnapshot? {
        guard let decoded = try AccountFile.load(CachedWorkspaceSnapshot.self, from: snapshotFileURL(for: accountID))
        else { return nil }

        let currentDate = now()
        guard decoded.schemaVersion == CachedWorkspaceSnapshot.currentSchemaVersion,
              decoded.accountID == accountID,
              decoded.sessionGeneration == expectedGeneration,
              currentDate.timeIntervalSince(decoded.savedAt) <= retentionPolicy.maxCacheAge
        else {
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

    private func prune(snapshot: CachedWorkspaceSnapshot, asOf currentDate: Date) -> CachedWorkspaceSnapshot {
        let cutoff = currentDate.addingTimeInterval(-retentionPolicy.maxMessageAge)
        let maxPerChat = max(0, retentionPolicy.maxMessagesPerChat)

        var prunedMessages: [ChatID: [ChatMessage]] = [:]
        prunedMessages.reserveCapacity(snapshot.messagesByChat.count)

        for (chatID, messages) in snapshot.messagesByChat {
            let scoped = messages.filter {
                $0.key.accountID == snapshot.accountID && $0.key.chatID == chatID && $0.timestamp >= cutoff
            }
            prunedMessages[chatID] = Array(scoped.suffix(maxPerChat))
        }

        let scopedConversations = snapshot.conversations.filter { $0.key.accountID == snapshot.accountID }
        let scopedEvents = snapshot.calendarEvents.filter { $0.key.accountID == snapshot.accountID }
        let scopedFolders = snapshot.mailFolders.filter { $0.accountID == snapshot.accountID }
        var scopedMail: [MailFolderID: [MailMessage]] = [:]
        for (folderID, items) in snapshot.mailByFolder {
            scopedMail[folderID] = items.filter { $0.key.accountID == snapshot.accountID }
        }
        return CachedWorkspaceSnapshot(
            schemaVersion: CachedWorkspaceSnapshot.currentSchemaVersion,
            accountID: snapshot.accountID,
            sessionGeneration: snapshot.sessionGeneration,
            savedAt: snapshot.savedAt,
            conversations: scopedConversations,
            messagesByChat: prunedMessages,
            draftsByChat: snapshot.draftsByChat,
            favoriteChatIDs: snapshot.favoriteChatIDs,
            calendarEvents: scopedEvents,
            mailFolders: scopedFolders,
            mailByFolder: scopedMail
        )
    }
}

enum AccountFile {
    static func load<T: Decodable>(_ type: T.Type, from url: URL) throws -> T? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: Data(contentsOf: url))
    }

    static func save(_ value: some Encodable, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        let fm = FileManager.default
        let permissions: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: permissions)
        try fm.setAttributes(permissions, ofItemAtPath: directory.path)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(value)

        let temp = directory.appendingPathComponent("\(UUID().uuidString).tmp")
        try data.write(to: temp, options: .withoutOverwriting)
        do {
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temp.path)
            if fm.fileExists(atPath: url.path) {
                _ = try fm.replaceItemAt(url, withItemAt: temp, options: .usingNewMetadataOnly)
            } else {
                try fm.moveItem(at: temp, to: url)
            }
        } catch {
            try? fm.removeItem(at: temp)
            throw error
        }
    }
}
