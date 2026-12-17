import Foundation

public struct SendReplyCommand: Equatable, Sendable {
    public let id: UUID
    public let destination: Destination
    public let body: String
    public let mentions: [Mention]

    public init(id: UUID = UUID(), destination: Destination, body: String, mentions: [Mention] = []) {
        self.id = id
        self.destination = destination
        self.body = body
        self.mentions = mentions
    }
}

public struct ToggleReactionCommand: Equatable, Sendable {
    public let id: UUID
    public let destination: Destination
    public let messageID: MessageID
    public let emoji: String
    public let reactor: ReactionReactor
    /// Pre-update message with its thread and reactions.
    public let snapshot: ChatMessage?

    public init(
        id: UUID = UUID(),
        destination: Destination,
        messageID: MessageID,
        emoji: String,
        reactor: ReactionReactor,
        snapshot: ChatMessage? = nil
    ) {
        self.id = id
        self.destination = destination
        self.messageID = messageID
        self.emoji = emoji
        self.reactor = reactor
        self.snapshot = snapshot
    }

    func validatedKey(for profile: AccountProfile) throws -> MessageKey {
        let key = MessageKey(accountID: profile.id, chatID: destination.chatID, messageID: messageID)
        guard destination.accountID == profile.id, reactor.userID == profile.userID,
              destination.targetMessageID == nil || destination.targetMessageID == messageID,
              snapshot == nil || snapshot?.key == key,
              snapshot == nil || destination.threadRootMessageID == nil || destination.threadRootMessageID == snapshot?.parentMessageID else {
            throw ChatServiceError.unavailable("Reaction does not match this account and message.")
        }
        return key
    }
}

public enum ChatEventPayload: Equatable, Sendable {
    case messageReceived(ChatMessage)
    case reactionUpdated(messageKey: MessageKey, emoji: String, reactor: ReactionReactor, isAdded: Bool)
    case connectionChanged(WorkspaceConnectionState)
}

public struct ChatEvent: Equatable, Sendable {
    public let eventID: EventID
    public let accountID: AccountID
    public let sessionGeneration: SessionGeneration
    public let chatID: ChatID?
    public let payload: ChatEventPayload

    public init(
        eventID: EventID,
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        chatID: ChatID? = nil,
        payload: ChatEventPayload
    ) {
        self.eventID = eventID
        self.accountID = accountID
        self.sessionGeneration = sessionGeneration
        self.chatID = chatID
        self.payload = payload
    }
}
