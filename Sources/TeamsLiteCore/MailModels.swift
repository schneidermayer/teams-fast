import Foundation

public struct MailAddress: Equatable, Hashable, Sendable, Codable {
    public let name: String
    public let address: String

    public var displayText: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? address : trimmed
    }

    public init(name: String, address: String) {
        self.name = name
        self.address = address
    }
}

public enum MailFolderKind: String, Hashable, Sendable, Codable, CaseIterable {
    case inbox
    case sent
    case drafts
    case archive
    case junk
    case trash
    case custom

    public var defaultFolderID: MailFolderID? {
        switch self {
        case .inbox: return .inbox
        case .sent: return .sent
        case .drafts: return .drafts
        case .archive: return .archive
        case .trash: return .trash
        case .junk, .custom: return nil
        }
    }

    public static func infer(from displayName: String) -> MailFolderKind {
        switch displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "inbox": return .inbox
        case "sent", "sent items", "sent mail": return .sent
        case "drafts": return .drafts
        case "archive": return .archive
        case "junk", "junk email", "spam": return .junk
        case "trash", "deleted items": return .trash
        default: return .custom
        }
    }
}

public struct MailFolder: Equatable, Sendable, Identifiable, Codable {
    public let id: MailFolderID
    public let accountID: AccountID
    public let kind: MailFolderKind
    public let displayName: String
    public var unreadCount: Int
    public var totalCount: Int

    public init(
        id: MailFolderID,
        accountID: AccountID,
        kind: MailFolderKind,
        displayName: String,
        unreadCount: Int = 0,
        totalCount: Int = 0
    ) {
        self.id = id
        self.accountID = accountID
        self.kind = kind
        self.displayName = displayName
        self.unreadCount = unreadCount
        self.totalCount = totalCount
    }
}

public enum MailImportance: String, Hashable, Sendable, Codable {
    case low
    case normal
    case high
}

public struct MailMessage: Equatable, Sendable, Identifiable, Codable {
    public let key: MailMessageKey
    public var id: MailMessageKey { key }
    public var messageID: MailMessageID { key.messageID }
    public var folderID: MailFolderID
    public let conversationID: String?
    public let subject: String
    public let from: MailAddress
    public let replyTo: [MailAddress]?
    public let to: [MailAddress]
    public let cc: [MailAddress]
    public let receivedAt: Date
    public let bodyPreview: String
    public let bodyText: String
    public var isRead: Bool
    public var isFlagged: Bool
    public let hasAttachments: Bool
    public let importance: MailImportance

    public init(
        key: MailMessageKey,
        folderID: MailFolderID,
        conversationID: String? = nil,
        subject: String,
        from: MailAddress,
        replyTo: [MailAddress]? = nil,
        to: [MailAddress] = [],
        cc: [MailAddress] = [],
        receivedAt: Date,
        bodyPreview: String,
        bodyText: String,
        isRead: Bool = false,
        isFlagged: Bool = false,
        hasAttachments: Bool = false,
        importance: MailImportance = .normal
    ) {
        self.key = key
        self.folderID = folderID
        self.conversationID = conversationID
        self.subject = subject
        self.from = from
        self.replyTo = replyTo
        self.to = to
        self.cc = cc
        self.receivedAt = receivedAt
        self.bodyPreview = bodyPreview
        self.bodyText = bodyText
        self.isRead = isRead
        self.isFlagged = isFlagged
        self.hasAttachments = hasAttachments
        self.importance = importance
    }
}

public enum MailFilter: String, CaseIterable, Sendable, Identifiable {
    case all
    case unread
    case flagged

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return "All"
        case .unread: return "Unread"
        case .flagged: return "Flagged"
        }
    }
}

public struct MailComposeDraft: Equatable, Sendable, Codable {
    public var to: String
    public var cc: String
    public var subject: String
    public var body: String
    public var replyToMessageID: MailMessageID?

    public init(
        to: String = "",
        cc: String = "",
        subject: String = "",
        body: String = "",
        replyToMessageID: MailMessageID? = nil
    ) {
        self.to = to
        self.cc = cc
        self.subject = subject
        self.body = body
        self.replyToMessageID = replyToMessageID
    }

    public var recipientAddresses: [String] { Self.parseAddresses(to) }
    public var ccAddresses: [String] { Self.parseAddresses(cc) }

    public var canSend: Bool {
        !recipientAddresses.isEmpty && !subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public static func reply(to message: MailMessage, replyAll: Bool = false, currentUserEmail: String? = nil) -> MailComposeDraft {
        let subject = message.subject.lowercased().hasPrefix("re:") ? message.subject : "Re: \(message.subject)"
        let replyAddresses = message.replyTo?.map(\.address).filter { !$0.isEmpty } ?? []
        let toList = replyAddresses.isEmpty ? [message.from.address] : replyAddresses
        var ccList: [String] = []
        if replyAll {
            let selfLower = currentUserEmail?.lowercased()
            let others = (message.to + message.cc)
                .map(\.address)
                .filter { addr in
                    let lower = addr.lowercased()
                    return !toList.contains(where: { $0.lowercased() == lower }) && lower != selfLower
                }
            ccList = Array(NSOrderedSet(array: others)) as? [String] ?? others
        }
        return MailComposeDraft(
            to: toList.joined(separator: ", "),
            cc: ccList.joined(separator: ", "),
            subject: subject,
            body: "\n\n---\nOn \(message.receivedAt.formatted(date: .abbreviated, time: .shortened)), \(message.from.displayText) wrote:\n\(message.bodyText)",
            replyToMessageID: message.messageID
        )
    }

    public static func forward(_ message: MailMessage) -> MailComposeDraft {
        let subject = message.subject.lowercased().hasPrefix("fwd:") ? message.subject : "Fwd: \(message.subject)"
        return MailComposeDraft(
            to: "",
            cc: "",
            subject: subject,
            body: "\n\n---------- Forwarded message ----------\nFrom: \(message.from.displayText) <\(message.from.address)>\nSubject: \(message.subject)\n\n\(message.bodyText)",
            replyToMessageID: nil
        )
    }

    private static func parseAddresses(_ raw: String) -> [String] {
        raw.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.contains("@") }
    }
}

public struct SendMailCommand: Equatable, Sendable {
    public let accountID: AccountID
    public let sessionGeneration: SessionGeneration
    public let to: [String]
    public let cc: [String]
    public let subject: String
    public let body: String
    public let replyToMessageID: MailMessageID?

    public init(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        to: [String],
        cc: [String] = [],
        subject: String,
        body: String,
        replyToMessageID: MailMessageID? = nil
    ) {
        self.accountID = accountID
        self.sessionGeneration = sessionGeneration
        self.to = to
        self.cc = cc
        self.subject = subject
        self.body = body
        self.replyToMessageID = replyToMessageID
    }
}

public struct MailSearchResult: Equatable, Sendable, Identifiable {
    public let id: MailMessageKey
    public let accountID: AccountID
    public let sessionGeneration: SessionGeneration
    public let accountName: String
    public let folderID: MailFolderID
    public let messageID: MailMessageID
    public let subject: String
    public let senderName: String
    public let preview: String
    public let receivedAt: Date

    public static func newestFirst(_ lhs: Self, _ rhs: Self) -> Bool {
        (lhs.receivedAt, lhs.messageID.rawValue) > (rhs.receivedAt, rhs.messageID.rawValue)
    }

    public init(
        id: MailMessageKey,
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        accountName: String,
        folderID: MailFolderID,
        messageID: MailMessageID,
        subject: String,
        senderName: String,
        preview: String,
        receivedAt: Date
    ) {
        self.id = id
        self.accountID = accountID
        self.sessionGeneration = sessionGeneration
        self.accountName = accountName
        self.folderID = folderID
        self.messageID = messageID
        self.subject = subject
        self.senderName = senderName
        self.preview = preview
        self.receivedAt = receivedAt
    }
}
