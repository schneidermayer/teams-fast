import Foundation

public protocol StringIdentifier: Hashable, Sendable, Codable, CustomStringConvertible {
    var rawValue: String { get }
    init(_ rawValue: String)
}

public extension StringIdentifier {
    var description: String { rawValue }
}

public struct AccountID: StringIdentifier {
    public let rawValue: String
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public static func generate() -> AccountID { AccountID("acct-\(UUID().uuidString.lowercased())") }
}

public struct TenantID: StringIdentifier {
    public let rawValue: String
    public init(_ rawValue: String) { self.rawValue = rawValue }
}

public struct UserID: StringIdentifier {
    public let rawValue: String
    public init(_ rawValue: String) { self.rawValue = rawValue }
}

public struct ChatID: StringIdentifier {
    public let rawValue: String
    public init(_ rawValue: String) { self.rawValue = rawValue }
}

public struct MessageID: StringIdentifier {
    public let rawValue: String
    public init(_ rawValue: String) { self.rawValue = rawValue }
}

public struct EventID: StringIdentifier {
    public let rawValue: String
    public init(_ rawValue: String) { self.rawValue = rawValue }
}

public struct CalendarEventID: StringIdentifier {
    public let rawValue: String
    public init(_ rawValue: String) { self.rawValue = rawValue }
}

public struct MailFolderID: StringIdentifier {
    public let rawValue: String
    public init(_ rawValue: String) { self.rawValue = rawValue }

    public static let inbox = MailFolderID("inbox")
    public static let sent = MailFolderID("sent")
    public static let drafts = MailFolderID("drafts")
    public static let archive = MailFolderID("archive")
    public static let trash = MailFolderID("trash")
}

public struct MailMessageID: StringIdentifier {
    public let rawValue: String
    public init(_ rawValue: String) { self.rawValue = rawValue }
}

public struct SessionGeneration: Hashable, Sendable, Codable, Comparable, CustomStringConvertible {
    public let rawValue: UInt64

    public init(_ rawValue: UInt64 = 1) {
        self.rawValue = rawValue
    }

    public func next() -> SessionGeneration {
        SessionGeneration(rawValue + 1)
    }

    public static func < (lhs: SessionGeneration, rhs: SessionGeneration) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var description: String { "gen-\(rawValue)" }
}

public struct ConversationKey: Hashable, Sendable, Codable {
    public let accountID: AccountID
    public let chatID: ChatID

    public init(accountID: AccountID, chatID: ChatID) {
        self.accountID = accountID
        self.chatID = chatID
    }
}

public struct MessageKey: Hashable, Sendable, Codable {
    public let accountID: AccountID
    public let chatID: ChatID
    public let messageID: MessageID

    public init(accountID: AccountID, chatID: ChatID, messageID: MessageID) {
        self.accountID = accountID
        self.chatID = chatID
        self.messageID = messageID
    }

    public var conversationKey: ConversationKey {
        ConversationKey(accountID: accountID, chatID: chatID)
    }
}

public struct CalendarEventKey: Hashable, Sendable, Codable {
    public let accountID: AccountID
    public let eventID: CalendarEventID

    public init(accountID: AccountID, eventID: CalendarEventID) {
        self.accountID = accountID
        self.eventID = eventID
    }
}

public struct MailMessageKey: Hashable, Sendable, Codable {
    public let accountID: AccountID
    public let messageID: MailMessageID

    public init(accountID: AccountID, messageID: MailMessageID) {
        self.accountID = accountID
        self.messageID = messageID
    }
}

public struct Destination: Hashable, Sendable, Codable {
    public let accountID: AccountID
    public let sessionGeneration: SessionGeneration
    public let chatID: ChatID
    public let threadRootMessageID: MessageID?
    public let targetMessageID: MessageID?

    public init(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        chatID: ChatID,
        threadRootMessageID: MessageID? = nil,
        targetMessageID: MessageID? = nil
    ) {
        self.accountID = accountID
        self.sessionGeneration = sessionGeneration
        self.chatID = chatID
        self.threadRootMessageID = threadRootMessageID
        self.targetMessageID = targetMessageID
    }

    public var conversationKey: ConversationKey {
        ConversationKey(accountID: accountID, chatID: chatID)
    }
}
