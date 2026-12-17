import Foundation

public enum WorkspaceSection: String, CaseIterable, Sendable, Identifiable {
    case activity, chat, direct, groups, meetings, channels, calendar, mail, calls

    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }

    public var isChat: Bool {
        switch self {
        case .chat, .direct, .groups, .meetings, .channels: true
        default: false
        }
    }

    public func includes(_ conversation: Conversation) -> Bool {
        self == .chat ? conversation.kind != .channel : self == conversation.section
    }
}

public enum AccountBadgeTone: String, Hashable, Sendable, Codable {
    case pine
    case cobalt
    case amber
    case plum
}

public struct AccountProfile: Equatable, Sendable, Identifiable, Codable {
    public let id: AccountID
    public let displayName: String
    public let userDisplayName: String
    public let userEmail: String?
    public let userID: UserID
    public let tenantID: TenantID
    public let tenantName: String
    public let badgeTone: AccountBadgeTone

    public init(
        id: AccountID,
        displayName: String,
        userDisplayName: String,
        userEmail: String? = nil,
        userID: UserID,
        tenantID: TenantID,
        tenantName: String,
        badgeTone: AccountBadgeTone
    ) {
        self.id = id
        self.displayName = displayName
        self.userDisplayName = userDisplayName
        self.userEmail = userEmail
        self.userID = userID
        self.tenantID = tenantID
        self.tenantName = tenantName
        self.badgeTone = badgeTone
    }
}

public enum ConversationKind: String, Hashable, Sendable, Codable, CaseIterable {
    case direct
    case group
    case channel

    public var accessibleKindLabel: String {
        switch self {
        case .direct: return "direct chat"
        case .group: return "group chat"
        case .channel: return "channel"
        }
    }
}

public struct Conversation: Equatable, Sendable, Identifiable, Codable {
    public let key: ConversationKey
    public var id: ConversationKey { key }
    public var chatID: ChatID { key.chatID }
    public var isMeeting: Bool { kind == .group && (chatID.rawValue.contains("meeting_") || subtitle == "Meeting chat") }
    public var section: WorkspaceSection {
        switch kind {
        case .direct: .direct
        case .group: isMeeting ? .meetings : .groups
        case .channel: .channels
        }
    }

    var usesSenderNames: Bool?

    static func groupTitle(_ names: [String]) -> String {
        let suffix = names.count > 3 ? " +\(names.count - 3)" : ""
        return names.prefix(3).joined(separator: ", ") + suffix
    }

    public let kind: ConversationKind
    public var title: String
    public var subtitle: String?
    public var teamID: String?
    public let peerID: UserID?
    public let preview: String?
    public var callRecipients: [String]?
    public let participants: [String]
    public var lastActivityAt: Date
    public var unreadCount: Int
    public var lastReadMessageID: MessageID?
    // Keep subsecond precision even when the cache encodes dates as whole seconds.
    var readThrough: TimeInterval?

    public init(
        key: ConversationKey,
        kind: ConversationKind,
        title: String,
        subtitle: String? = nil,
        teamID: String? = nil,
        participants: [String] = [],
        lastActivityAt: Date,
        unreadCount: Int = 0,
        lastReadMessageID: MessageID? = nil,
        peerID: UserID? = nil,
        preview: String? = nil,
        callRecipients: [String]? = nil
    ) {
        self.key = key
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.teamID = teamID
        self.participants = participants
        self.lastActivityAt = lastActivityAt
        self.unreadCount = unreadCount
        self.lastReadMessageID = lastReadMessageID
        self.peerID = peerID
        self.preview = preview
        self.callRecipients = callRecipients
    }
}

public struct ReactionReactor: Equatable, Hashable, Sendable, Codable {
    public let userID: UserID
    public let displayName: String
    var nativeKey: String?

    public init(userID: UserID, displayName: String) {
        self.userID = userID
        self.displayName = displayName
    }
}

public struct MessageReaction: Equatable, Sendable, Codable, Identifiable {
    public let emoji: String
    public var reactors: [ReactionReactor]
    public var id: String { emoji }
    public var count: Int { reactors.count }

    public init(emoji: String, reactors: [ReactionReactor]) {
        self.emoji = emoji
        self.reactors = reactors
    }

    public func contains(userID: UserID) -> Bool {
        reactors.contains(where: { $0.userID == userID })
    }

    func nativeKey(for userID: UserID) -> String? {
        (reactors.first { $0.userID == userID } ?? reactors.first)?.nativeKey
    }
}

public struct ChatMessage: Equatable, Sendable, Identifiable, Codable {
    public let key: MessageKey
    public var id: MessageKey { key }
    public var messageID: MessageID { key.messageID }
    public let senderName: String
    public let senderID: UserID?
    public let mentions: [Mention]?
    public let isFromCurrentUser: Bool
    public let body: String
    public let timestamp: Date
    public let parentMessageID: MessageID?
    public var reactions: [MessageReaction]

    public init(
        key: MessageKey,
        senderName: String,
        isFromCurrentUser: Bool,
        body: String,
        timestamp: Date,
        parentMessageID: MessageID? = nil,
        reactions: [MessageReaction] = [],
        senderID: UserID? = nil,
        mentions: [Mention]? = nil
    ) {
        self.key = key
        self.senderName = senderName
        self.senderID = senderID
        self.mentions = mentions
        self.isFromCurrentUser = isFromCurrentUser
        self.body = body
        self.timestamp = timestamp
        self.parentMessageID = parentMessageID
        self.reactions = reactions
    }

    func hasReaction(_ emoji: String, from userID: UserID) -> Bool {
        reactions.contains { $0.emoji == emoji && $0.contains(userID: userID) }
    }

    mutating func setReaction(_ emoji: String, from reactor: ReactionReactor, isAdded: Bool) {
        guard let index = reactions.firstIndex(where: { $0.emoji == emoji }) else {
            if isAdded {
                reactions.append(MessageReaction(emoji: emoji, reactors: [reactor]))
            }
            return
        }

        if isAdded {
            guard !reactions[index].contains(userID: reactor.userID) else { return }
            reactions[index].reactors.append(reactor)
        } else {
            reactions[index].reactors.removeAll { $0.userID == reactor.userID }
            if reactions[index].reactors.isEmpty {
                reactions.remove(at: index)
            }
        }
    }
}

public struct MessagePage: Equatable, Sendable {
    public let conversationKey: ConversationKey
    public let messages: [ChatMessage]
    public let hasMore: Bool

    public init(conversationKey: ConversationKey, messages: [ChatMessage], hasMore: Bool = false) {
        self.conversationKey = conversationKey
        self.messages = messages
        self.hasMore = hasMore
    }
}

public struct DraftState: Equatable, Sendable, Codable {
    public internal(set) var mentions: [Mention]?
    public var text: String
    public var replyingToMessageID: MessageID?

    public init(text: String = "", replyingToMessageID: MessageID? = nil) {
        self.text = text
        self.replyingToMessageID = replyingToMessageID
    }

    public var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public struct PendingSend: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let destination: Destination
    public let body: String
    public let createdAt: Date

    public init(id: UUID = UUID(), destination: Destination, body: String, createdAt: Date = Date()) {
        self.id = id
        self.destination = destination
        self.body = body
        self.createdAt = createdAt
    }
}

public enum WorkspaceConnectionState: Equatable, Sendable {
    case connected
    case unavailable(String)
    case signedOut

    public var isConnected: Bool { self == .connected }
}

public struct ScrollAnchor: Equatable, Sendable, Codable {
    public let messageID: MessageID?
    public let offsetFromBottom: Double
    public let isPinnedToBottom: Bool

    public init(
        messageID: MessageID? = nil,
        offsetFromBottom: Double = 0,
        isPinnedToBottom: Bool = true
    ) {
        self.messageID = messageID
        self.offsetFromBottom = offsetFromBottom
        self.isPinnedToBottom = isPinnedToBottom
    }
}

public enum TimelineRow: Equatable, Sendable, Identifiable {
    case rootMessage(ChatMessage, replyCount: Int, meetingURL: URL? = nil)
    case threadReply(ChatMessage, rootMessageID: MessageID, isLastReply: Bool, meetingURL: URL? = nil)

    public var id: MessageKey {
        message.key
    }

    public var message: ChatMessage {
        switch self {
        case .rootMessage(let message, _, _), .threadReply(let message, _, _, _):
            return message
        }
    }

    public var meetingURL: URL? {
        switch self {
        case .rootMessage(_, _, let url), .threadReply(_, _, _, let url):
            return url
        }
    }

    public var isReply: Bool {
        if case .threadReply = self { return true }
        return false
    }
}

public struct TimelineSnapshot: Equatable, Sendable {
    public private(set) var rows: [TimelineRow]
    public let rowIndexByMessageID: [MessageID: Int]

    public static let empty = TimelineSnapshot(rows: [], rowIndexByMessageID: [:])

    public init(rows: [TimelineRow], rowIndexByMessageID: [MessageID: Int]) {
        self.rows = rows
        self.rowIndexByMessageID = rowIndexByMessageID
    }

    mutating func updateReactions(from message: ChatMessage) {
        guard let index = rowIndexByMessageID[message.messageID], rows[index].id == message.key else { return }
        switch rows[index] {
        case .rootMessage(_, let count, let url):
            rows[index] = .rootMessage(message, replyCount: count, meetingURL: url)
        case .threadReply(_, let root, let last, let url):
            rows[index] = .threadReply(message, rootMessageID: root, isLastReply: last, meetingURL: url)
        }
    }
}

public enum MessageSearchScope: String, CaseIterable, Sendable, Identifiable {
    case currentChat
    case currentWorkspace
    case allWorkspaces

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .currentChat: return "This chat"
        case .currentWorkspace: return "This account"
        case .allWorkspaces: return "All accounts"
        }
    }
}

public struct MessageSearchResult: Equatable, Sendable, Identifiable {
    public let id: MessageKey
    public let destination: Destination
    public let accountName: String
    public let conversationTitle: String
    public let conversationKind: ConversationKind
    public let senderName: String
    public let body: String
    public let timestamp: Date
    public let isThreadReply: Bool

    static func newestFirst(_ lhs: Self, _ rhs: Self) -> Bool {
        (lhs.timestamp, lhs.id.messageID.rawValue) > (rhs.timestamp, rhs.id.messageID.rawValue)
    }

    public init(
        id: MessageKey,
        destination: Destination,
        accountName: String,
        conversationTitle: String,
        conversationKind: ConversationKind,
        senderName: String,
        body: String,
        timestamp: Date,
        isThreadReply: Bool
    ) {
        self.id = id
        self.destination = destination
        self.accountName = accountName
        self.conversationTitle = conversationTitle
        self.conversationKind = conversationKind
        self.senderName = senderName
        self.body = body
        self.timestamp = timestamp
        self.isThreadReply = isThreadReply
    }
}

public enum UnreadNavigationDirection: Sendable {
    case next
    case previous
}

public struct InAppAlert: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let accountName: String
    public let conversationTitle: String
    public let senderName: String
    public let preview: String
    public let destination: Destination
    public let messageKey: MessageKey
    public let receivedAt: Date

    public init(
        id: UUID = UUID(),
        accountName: String,
        conversationTitle: String,
        senderName: String,
        preview: String,
        destination: Destination,
        messageKey: MessageKey,
        receivedAt: Date = Date()
    ) {
        self.id = id
        self.accountName = accountName
        self.conversationTitle = conversationTitle
        self.senderName = senderName
        self.preview = preview
        self.destination = destination
        self.messageKey = messageKey
        self.receivedAt = receivedAt
    }
}

public struct QuickSwitchItem: Equatable, Sendable, Identifiable {
    public let id: ConversationKey
    public let destination: Destination
    public let kind: ConversationKind
    public let title: String
    public let subtitle: String?
    public let unreadCount: Int
    public let hasDraft: Bool
    public let accountName: String

    public init(
        id: ConversationKey,
        destination: Destination,
        kind: ConversationKind,
        title: String,
        subtitle: String?,
        unreadCount: Int,
        hasDraft: Bool,
        accountName: String
    ) {
        self.id = id
        self.destination = destination
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.unreadCount = unreadCount
        self.hasDraft = hasDraft
        self.accountName = accountName
    }
}
