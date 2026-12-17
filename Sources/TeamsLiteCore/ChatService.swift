import Foundation

public enum ChatServiceError: Error, Equatable, Sendable, LocalizedError {
    case unavailable(String)
    case conversationNotFound(ChatID)
    case messageNotFound(MessageID)
    case eventNotFound(CalendarEventID)
    case mailNotFound(MailMessageID)
    case sendFailed(String)
    case readOnlyMode(String)
    case rateLimited(retryAfterSeconds: Int?)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .unavailable(let reason), .sendFailed(let reason), .readOnlyMode(let reason):
            return reason
        case .conversationNotFound(let chatID):
            return "Conversation \(chatID.rawValue) was not found."
        case .messageNotFound(let messageID):
            return "Message \(messageID.rawValue) was not found."
        case .eventNotFound(let eventID):
            return "Event \(eventID.rawValue) was not found."
        case .mailNotFound(let mailID):
            return "Mail \(mailID.rawValue) was not found."
        case .rateLimited(let seconds):
            return seconds.map { "Rate limited by service — retry after \($0)s." }
                ?? "Rate limited by service — please retry later."
        case .cancelled:
            return "Operation cancelled."
        }
    }
}

public protocol ChatService: Sendable {
    nonisolated var isReadOnly: Bool { get }
    nonisolated var supportsCalendar: Bool { get }
    nonisolated var supportsMail: Bool { get }

    nonisolated var supportsChannels: Bool { get }
    nonisolated var canSendChannelMessages: Bool { get }
    nonisolated var canEditCalendar: Bool { get }
    nonisolated var canEditMail: Bool { get }
    nonisolated var canSendMail: Bool { get }

    // Chat
    func listChannels(accountID: AccountID, sessionGeneration: SessionGeneration) async throws -> [Conversation]
    func listConversations(accountID: AccountID, sessionGeneration: SessionGeneration) async throws -> [Conversation]
    func fetchMessages(for destination: Destination, limit: Int, before messageID: MessageID?) async throws -> MessagePage
    func sendReply(_ command: SendReplyCommand) async throws -> ChatMessage
    func toggleReaction(_ command: ToggleReactionCommand) async throws -> ChatMessage
    func events(accountID: AccountID, sessionGeneration: SessionGeneration) -> AsyncStream<ChatEvent>

    // Calendar
    func listCalendarEvents(accountID: AccountID, sessionGeneration: SessionGeneration, from: Date, to: Date) async throws -> [CalendarEvent]
    func respondToCalendarEvent(accountID: AccountID, sessionGeneration: SessionGeneration, eventID: CalendarEventID, response: CalendarResponseStatus) async throws -> CalendarEvent
    func createCalendarEvent(_ request: CreateCalendarEventRequest) async throws -> CalendarEvent
    func deleteCalendarEvent(accountID: AccountID, sessionGeneration: SessionGeneration, eventID: CalendarEventID) async throws

    // Mail
    func listMailFolders(accountID: AccountID, sessionGeneration: SessionGeneration) async throws -> [MailFolder]
    func listMailMessages(accountID: AccountID, sessionGeneration: SessionGeneration, folderID: MailFolderID, limit: Int) async throws -> [MailMessage]
    func setMailRead(accountID: AccountID, sessionGeneration: SessionGeneration, messageID: MailMessageID, isRead: Bool) async throws -> MailMessage
    func setMailFlagged(accountID: AccountID, sessionGeneration: SessionGeneration, messageID: MailMessageID, isFlagged: Bool) async throws -> MailMessage
    func moveMailMessage(accountID: AccountID, sessionGeneration: SessionGeneration, messageID: MailMessageID, toFolderID: MailFolderID) async throws -> MailMessage
    func deleteMailMessage(accountID: AccountID, sessionGeneration: SessionGeneration, messageID: MailMessageID) async throws
    func sendMail(_ command: SendMailCommand) async throws -> MailMessage
}

public extension ChatService {
    nonisolated var isReadOnly: Bool { false }
    nonisolated var supportsCalendar: Bool { false }
    nonisolated var supportsMail: Bool { false }

    nonisolated var supportsChannels: Bool { false }
    nonisolated var canSendChannelMessages: Bool { !isReadOnly }
    nonisolated var canEditCalendar: Bool { supportsCalendar && !isReadOnly }
    nonisolated var canEditMail: Bool { supportsMail && !isReadOnly }
    nonisolated var canSendMail: Bool { supportsMail && !isReadOnly }

    func listChannels(accountID: AccountID, sessionGeneration: SessionGeneration) async throws -> [Conversation] { [] }

    func fetchMessages(for destination: Destination, limit: Int) async throws -> MessagePage {
        try await fetchMessages(for: destination, limit: limit, before: nil)
    }

    func listCalendarEvents(accountID: AccountID, sessionGeneration: SessionGeneration, from: Date, to: Date) async throws -> [CalendarEvent] { [] }
    func respondToCalendarEvent(accountID: AccountID, sessionGeneration: SessionGeneration, eventID: CalendarEventID, response: CalendarResponseStatus) async throws -> CalendarEvent {
        throw ChatServiceError.readOnlyMode("Calendar updates are not enabled for this account.")
    }
    func createCalendarEvent(_ request: CreateCalendarEventRequest) async throws -> CalendarEvent {
        throw ChatServiceError.readOnlyMode("Creating calendar events is not enabled for this account.")
    }
    func deleteCalendarEvent(accountID: AccountID, sessionGeneration: SessionGeneration, eventID: CalendarEventID) async throws {
        throw ChatServiceError.readOnlyMode("Deleting calendar events is not enabled for this account.")
    }

    func listMailFolders(accountID: AccountID, sessionGeneration: SessionGeneration) async throws -> [MailFolder] { [] }
    func listMailMessages(accountID: AccountID, sessionGeneration: SessionGeneration, folderID: MailFolderID, limit: Int) async throws -> [MailMessage] { [] }
    func setMailRead(accountID: AccountID, sessionGeneration: SessionGeneration, messageID: MailMessageID, isRead: Bool) async throws -> MailMessage {
        throw ChatServiceError.readOnlyMode("Mail updates are not enabled for this account.")
    }
    func setMailFlagged(accountID: AccountID, sessionGeneration: SessionGeneration, messageID: MailMessageID, isFlagged: Bool) async throws -> MailMessage {
        throw ChatServiceError.readOnlyMode("Mail updates are not enabled for this account.")
    }
    func moveMailMessage(accountID: AccountID, sessionGeneration: SessionGeneration, messageID: MailMessageID, toFolderID: MailFolderID) async throws -> MailMessage {
        throw ChatServiceError.readOnlyMode("Moving mail is not enabled for this account.")
    }
    func deleteMailMessage(accountID: AccountID, sessionGeneration: SessionGeneration, messageID: MailMessageID) async throws {
        throw ChatServiceError.readOnlyMode("Deleting mail is not enabled for this account.")
    }
    func sendMail(_ command: SendMailCommand) async throws -> MailMessage {
        throw ChatServiceError.readOnlyMode("Sending mail is not enabled for this account.")
    }
}
