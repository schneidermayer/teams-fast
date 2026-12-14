import Foundation

public enum ChatServiceError: Error, Equatable, Sendable, LocalizedError {
    case unavailable(String)
    case conversationNotFound(ChatID)
    case messageNotFound(MessageID)
    case sendFailed(String)
    case readOnlyMode(String)
    case rateLimited(retryAfterSeconds: Int?)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .unavailable(let reason):
            return reason
        case .conversationNotFound(let chatID):
            return "Conversation \(chatID.rawValue) was not found."
        case .messageNotFound(let messageID):
            return "Message \(messageID.rawValue) was not found."
        case .sendFailed(let reason):
            return reason
        case .readOnlyMode(let reason):
            return reason
        case .rateLimited(let retryAfterSeconds):
            if let seconds = retryAfterSeconds {
                return "Rate limited by service — retry after \(seconds)s."
            }
            return "Rate limited by service — please retry later."
        case .cancelled:
            return "Operation cancelled."
        }
    }
}

public protocol ChatService: Sendable {
    nonisolated var isReadOnly: Bool { get }
    func listConversations(accountID: AccountID, sessionGeneration: SessionGeneration) async throws -> [Conversation]
    func fetchMessages(for destination: Destination, limit: Int) async throws -> MessagePage
    func fetchMessages(for destination: Destination, limit: Int, before messageID: MessageID?) async throws -> MessagePage
    func fetchThread(for destination: Destination, rootMessageID: MessageID) async throws -> [ChatMessage]
    func sendReply(_ command: SendReplyCommand) async throws -> ChatMessage
    func toggleReaction(_ command: ToggleReactionCommand) async throws -> ChatMessage
    func events(accountID: AccountID, sessionGeneration: SessionGeneration) -> AsyncStream<ChatEvent>
}

public extension ChatService {
    nonisolated var isReadOnly: Bool { false }

    func fetchMessages(for destination: Destination, limit: Int, before messageID: MessageID?) async throws -> MessagePage {
        try await fetchMessages(for: destination, limit: limit)
    }
}
