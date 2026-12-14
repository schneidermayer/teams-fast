import Foundation

public struct GraphClientConfiguration: Equatable, Sendable {
    public let clientID: String
    public let tenantID: String
    public let scopes: [String]
    public let allowSend: Bool
    public let baseURL: URL

    public init(
        clientID: String,
        tenantID: String,
        scopes: [String] = ["Chat.Read"],
        allowSend: Bool = false,
        baseURL: URL = URL(string: "https://graph.microsoft.com/v1.0")!
    ) {
        self.clientID = clientID
        self.tenantID = tenantID
        self.scopes = scopes
        self.allowSend = allowSend
        self.baseURL = baseURL
    }
}

public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionHTTPTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw ChatServiceError.unavailable("Received a non-HTTP response.")
        }
        return (data, httpResponse)
    }
}

public protocol GraphTokenProvider: Sendable {
    func accessToken(for accountID: AccountID) async throws -> String
}

public struct CredentialStoreTokenProvider: GraphTokenProvider {
    private let store: any CredentialStore
    private let now: @Sendable () -> Date

    public init(
        store: any CredentialStore,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.now = now
    }

    public func accessToken(for accountID: AccountID) async throws -> String {
        guard let credentials = try store.load(for: accountID) else {
            throw ChatServiceError.unavailable("Sign-in required for this account.")
        }
        if credentials.isExpired(asOf: now()) {
            throw ChatServiceError.unavailable("Session token expired — please sign in again.")
        }
        let token = credentials.accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            throw ChatServiceError.unavailable("Missing access token for this account.")
        }
        return token
    }
}

public actor GraphChatService: ChatService {
    public let profile: AccountProfile
    public let configuration: GraphClientConfiguration

    private let tokenProvider: any GraphTokenProvider
    private let transport: any HTTPTransport
    private var cachedMessagesByChat: [ChatID: [ChatMessage]] = [:]

    public init(
        profile: AccountProfile,
        configuration: GraphClientConfiguration,
        tokenProvider: any GraphTokenProvider,
        transport: any HTTPTransport = URLSessionHTTPTransport()
    ) {
        self.profile = profile
        self.configuration = configuration
        self.tokenProvider = tokenProvider
        self.transport = transport
    }

    public func listConversations(
        accountID: AccountID,
        sessionGeneration: SessionGeneration
    ) async throws -> [Conversation] {
        try Task.checkCancellation()
        guard accountID == profile.id else {
            throw ChatServiceError.unavailable("Account mismatch for Graph service.")
        }

        let url = configuration.baseURL
            .appendingPathComponent("me")
            .appendingPathComponent("chats")
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "$top", value: "50")]
        guard let requestURL = components?.url else {
            throw ChatServiceError.unavailable("Invalid Graph chats endpoint.")
        }

        let data = try await performGET(url: requestURL)
        let response = try decode(GraphListResponse<GraphChatDTO>.self, from: data)
        let now = Date()

        return response.value.map { dto in
            let kind: ConversationKind
            switch dto.chatType?.lowercased() {
            case "oneonone":
                kind = .direct
            case "group", "meeting":
                kind = .group
            default:
                kind = .group
            }

            let title: String
            if let topic = dto.topic?.trimmingCharacters(in: .whitespacesAndNewlines), !topic.isEmpty {
                title = topic
            } else {
                title = kind == .direct ? "Direct Chat" : "Group Chat"
            }

            let activityDate = parseISO8601(dto.lastUpdatedDateTime) ?? parseISO8601(dto.createdDateTime) ?? now
            return Conversation(
                key: ConversationKey(accountID: profile.id, chatID: ChatID(dto.id)),
                kind: kind,
                title: title,
                subtitle: dto.chatType,
                participants: [],
                lastActivityAt: activityDate,
                unreadCount: 0,
                lastReadMessageID: nil
            )
        }
    }

    public func fetchMessages(for destination: Destination, limit: Int) async throws -> MessagePage {
        try await fetchMessages(for: destination, limit: limit, before: nil)
    }

    public func fetchMessages(
        for destination: Destination,
        limit: Int,
        before messageID: MessageID?
    ) async throws -> MessagePage {
        try Task.checkCancellation()
        guard destination.accountID == profile.id else {
            throw ChatServiceError.unavailable("Account mismatch for Graph service.")
        }

        let capped = max(1, min(limit, 50))
        let url = configuration.baseURL
            .appendingPathComponent("me")
            .appendingPathComponent("chats")
            .appendingPathComponent(destination.chatID.rawValue)
            .appendingPathComponent("messages")
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "$top", value: String(capped))]
        guard let requestURL = components?.url else {
            throw ChatServiceError.unavailable("Invalid Graph messages endpoint.")
        }

        let data = try await performGET(url: requestURL)
        let response = try decode(GraphListResponse<GraphChatMessageDTO>.self, from: data)

        var parsed: [ChatMessage] = response.value.compactMap { dto in
            let rawContent = dto.body?.content ?? ""
            let plainText: String
            if dto.body?.contentType?.lowercased() == "html" {
                plainText = Self.stripHTML(rawContent)
            } else {
                plainText = rawContent.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !plainText.isEmpty else { return nil }

            let senderName = dto.from?.user?.displayName ?? "Unknown"
            let senderID = dto.from?.user?.id
            let isCurrentUser = senderID == profile.userID.rawValue
            let timestamp = parseISO8601(dto.createdDateTime) ?? Date()

            return ChatMessage(
                key: MessageKey(
                    accountID: profile.id,
                    chatID: destination.chatID,
                    messageID: MessageID(dto.id)
                ),
                senderName: senderName,
                isFromCurrentUser: isCurrentUser,
                body: plainText,
                timestamp: timestamp,
                parentMessageID: dto.replyToId.map(MessageID.init)
            )
        }

        parsed.sort { $0.timestamp < $1.timestamp }
        cachedMessagesByChat[destination.chatID] = parsed

        if let messageID, let idx = parsed.firstIndex(where: { $0.messageID == messageID }) {
            let older = Array(parsed[..<idx])
            return MessagePage(
                conversationKey: destination.conversationKey,
                messages: older,
                hasMore: response.nextLink != nil
            )
        }

        return MessagePage(
            conversationKey: destination.conversationKey,
            messages: parsed,
            hasMore: response.nextLink != nil
        )
    }

    public func fetchThread(for destination: Destination, rootMessageID: MessageID) async throws -> [ChatMessage] {
        let cached = cachedMessagesByChat[destination.chatID] ?? []
        return cached.filter { $0.messageID == rootMessageID || $0.parentMessageID == rootMessageID }
    }

    public func sendReply(_ command: SendReplyCommand) async throws -> ChatMessage {
        guard configuration.allowSend else {
            throw ChatServiceError.readOnlyMode(
                "This Graph connection is in read-only mode (Chat.Read). Enable ChatMessage.Send only with tenant authorization."
            )
        }
        try Task.checkCancellation()
        guard command.destination.accountID == profile.id else {
            throw ChatServiceError.unavailable("Account mismatch for Graph service.")
        }

        let token = try await tokenProvider.accessToken(for: profile.id)
        let url = configuration.baseURL
            .appendingPathComponent("me")
            .appendingPathComponent("chats")
            .appendingPathComponent(command.destination.chatID.rawValue)
            .appendingPathComponent("messages")

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let payload = GraphSendMessageRequest(
            body: GraphMessageBodyDTO(contentType: "text", content: command.body)
        )
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, httpResponse) = try await transport.send(request)
        try validateHTTPResponse(httpResponse)

        let dto = try decode(GraphChatMessageDTO.self, from: data)
        let message = ChatMessage(
            key: MessageKey(
                accountID: profile.id,
                chatID: command.destination.chatID,
                messageID: MessageID(dto.id)
            ),
            senderName: dto.from?.user?.displayName ?? profile.userDisplayName,
            isFromCurrentUser: true,
            body: command.body,
            timestamp: parseISO8601(dto.createdDateTime) ?? Date(),
            parentMessageID: command.destination.threadRootMessageID
        )
        cachedMessagesByChat[command.destination.chatID, default: []].append(message)
        return message
    }

    public func toggleReaction(_ command: ToggleReactionCommand) async throws -> ChatMessage {
        throw ChatServiceError.readOnlyMode(
            "Reactions over Microsoft Graph require separate API permission review and are disabled in read-only preview."
        )
    }

    public nonisolated func events(
        accountID: AccountID,
        sessionGeneration: SessionGeneration
    ) -> AsyncStream<ChatEvent> {
        // Passive stream: no repeating polling timer (complies with Microsoft Graph Teams polling limits).
        AsyncStream { continuation in
            continuation.onTermination = { @Sendable _ in }
        }
    }

    // MARK: - Helpers

    private func performGET(url: URL) async throws -> Data {
        let token = try await tokenProvider.accessToken(for: profile.id)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, httpResponse) = try await transport.send(request)
        try validateHTTPResponse(httpResponse)
        return data
    }

    private func validateHTTPResponse(_ response: HTTPURLResponse) throws {
        switch response.statusCode {
        case 200..<300:
            return
        case 401, 403:
            throw ChatServiceError.unavailable("Authorization required or tenant consent revoked (HTTP \(response.statusCode)).")
        case 429, 503:
            let retryHeader = response.value(forHTTPHeaderField: "Retry-After")
            let retrySeconds = retryHeader.flatMap(Int.init)
            throw ChatServiceError.rateLimited(retryAfterSeconds: retrySeconds)
        default:
            throw ChatServiceError.unavailable("Graph request failed (HTTP \(response.statusCode)).")
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw ChatServiceError.unavailable("Failed to parse Graph response: \(error.localizedDescription)")
        }
    }

    private func parseISO8601(_ value: String?) -> Date? {
        guard let value else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: value)
    }

    public static func stripHTML(_ html: String) -> String {
        var result = ""
        result.reserveCapacity(html.count)
        var insideTag = false
        for char in html {
            if char == "<" {
                insideTag = true
            } else if char == ">" {
                insideTag = false
            } else if !insideTag {
                result.append(char)
            }
        }
        let entities: [(String, String)] = [
            ("&nbsp;", " "),
            ("&amp;", "&"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&#39;", "'"),
            ("&apos;", "'"),
        ]
        for (entity, replacement) in entities {
            result = result.replacingOccurrences(of: entity, with: replacement)
        }
        return result
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Graph DTOs

private struct GraphListResponse<T: Decodable>: Decodable {
    let value: [T]
    let nextLink: String?

    enum CodingKeys: String, CodingKey {
        case value
        case nextLink = "@odata.nextLink"
    }
}

private struct GraphChatDTO: Decodable {
    let id: String
    let topic: String?
    let chatType: String?
    let createdDateTime: String?
    let lastUpdatedDateTime: String?
}

private struct GraphChatMessageDTO: Decodable {
    let id: String
    let replyToId: String?
    let createdDateTime: String?
    let from: GraphFromDTO?
    let body: GraphMessageBodyDTO?
}

private struct GraphFromDTO: Decodable {
    let user: GraphUserDTO?
}

private struct GraphUserDTO: Decodable {
    let id: String?
    let displayName: String?
}

private struct GraphMessageBodyDTO: Codable {
    let contentType: String?
    let content: String?
}

private struct GraphSendMessageRequest: Encodable {
    let body: GraphMessageBodyDTO
}
