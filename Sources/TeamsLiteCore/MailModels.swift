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

    public static func infer(from displayName: String) -> MailFolderKind {
        switch displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "inbox", "posteingang", "boîte de réception", "posta in arrivo": return .inbox
        case "sent", "sent items", "sent mail", "gesendete elemente", "éléments envoyés", "posta inviata": return .sent
        case "drafts", "entwürfe", "brouillons", "bozze": return .drafts
        case "archive", "archiv", "archivio": return .archive
        case "junk", "junk email", "junk-e-mail", "spam", "courrier indésirable", "posta indesiderata": return .junk
        case "trash", "deleted items", "gelöschte elemente", "éléments supprimés", "posta eliminata": return .trash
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

    /// Keep the original URL (including Outlook Safe Links) behind a short, readable label.
    public var readableBody: AttributedString {
        var result = AttributedString()
        var start = bodyText.startIndex
        for match in bodyText.matches(of: /https?:\/\/[^<>\s\]]+/) {
            let text = match.output
            guard let url = URL(string: String(text)), let host = url.host, url.user == nil else { continue }
            result += AttributedString(bodyText[start..<match.range.lowerBound])
            var link = AttributedString(text.count > 64 ? "\(host)/…" : String(text))
            link.link = url
            result += link
            start = match.range.upperBound
        }
        result += AttributedString(bodyText[start...])
        return result
    }

    func matches(_ query: String) -> Bool {
        [subject, bodyPreview, bodyText].contains { $0.localizedStandardContains(query) } ||
            ([from] + to + cc).contains { $0.displayText.localizedStandardContains(query) || $0.address.localizedStandardContains(query) }
    }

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

public struct MailPage: Sendable {
    public let messages: [MailMessage]
    public let nextPage: URL?

    public init(messages: [MailMessage], nextPage: URL? = nil) {
        self.messages = messages
        self.nextPage = nextPage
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
        let recipients = recipientAddresses
        guard !recipients.isEmpty, !subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return (recipients + ccAddresses).allSatisfy { $0.wholeMatch(of: /[^@\s<>]+@[^@\s<>]+/) != nil }
    }

    public static func reply(to message: MailMessage, replyAll: Bool = false, currentUserEmail: String? = nil) -> MailComposeDraft {
        let subject = message.subject.lowercased().hasPrefix("re:") ? message.subject : "Re: \(message.subject)"
        let replyAddresses = message.replyTo?.map(\.address).filter { !$0.isEmpty } ?? []
        let toList = replyAddresses.isEmpty ? [message.from.address] : replyAddresses
        var ccList: [String] = []
        if replyAll {
            var seen = Set(toList.map { $0.lowercased() })
            if let currentUserEmail { seen.insert(currentUserEmail.lowercased()) }
            ccList = (message.to + message.cc).map(\.address).filter { seen.insert($0.lowercased()).inserted }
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
            .filter { !$0.isEmpty }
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
