import Foundation

public struct AccountID: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public static func generate() -> AccountID {
        AccountID("acct-\(UUID().uuidString.lowercased())")
    }

    public var description: String { rawValue }
}

public struct TenantID: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }
}

public struct UserID: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }
}

public struct ChatID: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }
}

public struct MessageID: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }
}

public struct EventID: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }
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
