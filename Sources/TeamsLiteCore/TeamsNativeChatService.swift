import Foundation

/// Read-only Teams desktop chat transport. Microsoft issues an AAD token for
/// api.spaces.skype.com, then authz returns the regional chat service and a
/// Skype token. Both tokens stay scoped to this account and the returned host.
public actor TeamsNativeChatService: ChatService {
    public let profile: AccountProfile
    public let configuration: GraphClientConfiguration
    public nonisolated var isReadOnly: Bool { true }
    public nonisolated var supportsCalendar: Bool { false }
    public nonisolated var supportsMail: Bool { false }

    private struct Settings: Sendable {
        let chatService: URL
        let skypeToken: String
    }

    private let tokenProvider: any GraphTokenProvider
    private let transport: any HTTPTransport
    private var cachedSettings: Settings?
    private var nextLinkByChat: [ChatID: URL] = [:]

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
        try verifyAccount(accountID)
        let settings = try await settings()
        let url = try endpoint(
            settings.chatService,
            "/v1/users/ME/conversations",
            query: [("view", "msnp24Equivalent"), ("pageSize", "50")]
        )
        let data = try await send(url, settings: settings)
        let response = try decode(TeamsConversationList.self, from: data)
        let now = Date()

        return response.conversations.map { conversation in
            let properties = conversation.threadProperties
            let members = conversation.members ?? properties?.members ?? []
            let participants = members.compactMap { $0.displayName }
            let otherNames = members.filter { !$0.id.hasSuffix(profile.userID.rawValue) }.compactMap(\.displayName)
            let direct = properties?.uniqueRosterThread == "true" || conversation.type?.lowercased() == "conversation"
            let kind: ConversationKind = direct ? .direct : .group
            let topic = trimmed(properties?.topic)
            let title: String
            if let topic {
                title = topic
            } else if direct {
                title = otherNames.first ?? trimmed(conversation.lastMessage?.imDisplayName) ?? "Direct Chat"
            } else if otherNames.isEmpty {
                title = "Group Chat"
            } else if otherNames.count <= 3 {
                title = otherNames.joined(separator: ", ")
            } else {
                title = "\(otherNames.prefix(3).joined(separator: ", ")) +\(otherNames.count - 3)"
            }

            let activity = Self.messageDate(conversation.lastMessage) ?? now
            let lastMessageID = conversation.lastMessage?.id.flatMap(Int64.init)
            let readHorizon = conversation.properties?.consumptionHorizon?
                .split(separator: ";").first.flatMap { Int64($0) }
            let fromCurrentUser = conversation.lastMessage?.from?.hasSuffix(profile.userID.rawValue) == true
            let unread: Int
            if fromCurrentUser {
                unread = 0
            } else if let lastMessageID {
                unread = readHorizon.map { lastMessageID > $0 ? 1 : 0 } ?? 1
            } else {
                unread = 0
            }

            return Conversation(
                key: ConversationKey(accountID: profile.id, chatID: ChatID(conversation.id)),
                kind: kind,
                title: title,
                subtitle: direct ? "oneOnOne" : "group",
                participants: participants,
                lastActivityAt: activity,
                unreadCount: unread
            )
        }
    }

    public func fetchMessages(
        for destination: Destination,
        limit: Int,
        before messageID: MessageID?
    ) async throws -> MessagePage {
        try verifyAccount(destination.accountID)
        let settings = try await settings()
        let requestURL: URL
        if messageID != nil {
            guard let next = nextLinkByChat[destination.chatID] else {
                return MessagePage(conversationKey: destination.conversationKey, messages: [], hasMore: false)
            }
            guard Self.isTrustedTeamsURL(next) else {
                nextLinkByChat.removeValue(forKey: destination.chatID)
                throw ChatServiceError.unavailable("Rejected untrusted Teams pagination link.")
            }
            requestURL = next
        } else {
            let escapedID = destination.chatID.rawValue.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)?
                .replacingOccurrences(of: ":", with: "%3A")
                .replacingOccurrences(of: "@", with: "%40") ?? destination.chatID.rawValue
            requestURL = try endpoint(
                settings.chatService,
                "/v1/users/ME/conversations/\(escapedID)/messages",
                query: [
                    ("view", "msnp24Equivalent"),
                    ("pageSize", String(max(1, min(limit, 200)))),
                    ("startTime", "1"),
                ]
            )
        }

        let data = try await send(requestURL, settings: settings)
        let response = try decode(TeamsMessageList.self, from: data)
        let messages = response.messages.compactMap { message -> ChatMessage? in
            guard let id = message.id,
                  let content = message.content,
                  message.messageType?.hasPrefix("ThreadActivity/") != true,
                  message.messageType?.hasPrefix("Event/") != true
            else { return nil }
            let plain = GraphChatService.stripHTML(content)
            guard !plain.isEmpty else { return nil }
            return ChatMessage(
                key: MessageKey(accountID: profile.id, chatID: destination.chatID, messageID: MessageID(id)),
                senderName: trimmed(message.imDisplayName) ?? "Unknown",
                isFromCurrentUser: message.from?.hasSuffix(profile.userID.rawValue) == true,
                body: plain,
                timestamp: Self.messageDate(message) ?? Date(),
                parentMessageID: message.properties?.parentMessageID.map { MessageID(String($0)) }
            )
        }.sorted { $0.timestamp < $1.timestamp }

        if let next = response.metadata.backwardLink.flatMap(URL.init(string:)), Self.isTrustedTeamsURL(next) {
            nextLinkByChat[destination.chatID] = next
        } else {
            nextLinkByChat.removeValue(forKey: destination.chatID)
        }
        return MessagePage(
            conversationKey: destination.conversationKey,
            messages: messages,
            hasMore: nextLinkByChat[destination.chatID] != nil
        )
    }

    public func sendReply(_ command: SendReplyCommand) async throws -> ChatMessage {
        throw ChatServiceError.readOnlyMode("Native Teams sending is not enabled yet.")
    }

    public func toggleReaction(_ command: ToggleReactionCommand) async throws -> ChatMessage {
        throw ChatServiceError.readOnlyMode("Native Teams reactions are not enabled yet.")
    }

    public nonisolated func events(
        accountID: AccountID,
        sessionGeneration: SessionGeneration
    ) -> AsyncStream<ChatEvent> {
        AsyncStream { $0.finish() }
    }

    private func verifyAccount(_ accountID: AccountID) throws {
        try Task.checkCancellation()
        guard accountID == profile.id else {
            throw ChatServiceError.unavailable("Account mismatch for Teams native service.")
        }
    }

    private func settings() async throws -> Settings {
        if let cachedSettings { return cachedSettings }
        let accessToken = try await tokenProvider.accessToken(for: profile.id)
        var request = URLRequest(url: URL(string: "https://teams.microsoft.com/api/authsvc/v1.0/authz")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(EntraOAuthConfiguration.microsoftTeamsUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("maglev", forHTTPHeaderField: "x-ms-client-type")
        request.setValue("True", forHTTPHeaderField: "x-ms-migration")
        request.setValue("50/26113008715", forHTTPHeaderField: "x-ms-client-version")
        request.setValue("TokenRefresh", forHTTPHeaderField: "ms-teams-authz-type")
        request.setValue("true", forHTTPHeaderField: "claimschallengecapable")
        request.setValue(UUID().uuidString.lowercased(), forHTTPHeaderField: "x-ms-request-id")
        request.setValue(UUID().uuidString.lowercased(), forHTTPHeaderField: "clientrequestid")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await transport.send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw ChatServiceError.unavailable("Teams native authorization failed (HTTP \(response.statusCode)): \(Self.errorDetail(data)).")
        }
        let auth = try decode(TeamsAuthResponse.self, from: data)
        guard Self.isTrustedTeamsURL(auth.regionGtms.chatService) else {
            throw ChatServiceError.unavailable("Teams returned an untrusted chat service URL.")
        }
        let settings = Settings(chatService: auth.regionGtms.chatService, skypeToken: auth.tokens.skypeToken)
        cachedSettings = settings
        return settings
    }

    private func send(_ url: URL, settings: Settings) async throws -> Data {
        let token = try await tokenProvider.accessToken(for: profile.id)
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("skypetoken=\(settings.skypeToken)", forHTTPHeaderField: "Authentication")
        request.setValue(EntraOAuthConfiguration.microsoftTeamsUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("50/26113008715", forHTTPHeaderField: "x-ms-client-version")
        request.setValue("True", forHTTPHeaderField: "x-ms-migration")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await transport.send(request)
        guard (200..<300).contains(response.statusCode) else {
            if response.statusCode == 401 || response.statusCode == 403 {
                cachedSettings = nil
            }
            if response.statusCode == 429 || response.statusCode == 503 {
                throw ChatServiceError.rateLimited(retryAfterSeconds: response.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init))
            }
            throw ChatServiceError.unavailable("Teams native chat request failed (HTTP \(response.statusCode)): \(Self.errorDetail(data)).")
        }
        return data
    }

    private func endpoint(_ base: URL, _ path: String, query: [(String, String)]) throws -> URL {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw ChatServiceError.unavailable("Invalid Teams chat URL.")
        }
        components.percentEncodedPath = components.percentEncodedPath + path
        components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let url = components.url else { throw ChatServiceError.unavailable("Invalid Teams chat URL.") }
        return url
    }

    private static func isTrustedTeamsURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased(), !host.isEmpty else { return false }
        return host == "teams.microsoft.com" || host.hasSuffix(".teams.microsoft.com")
            || host == "teams.cloud.microsoft" || host.hasSuffix(".teams.cloud.microsoft")
            || host.hasSuffix(".skype.com")
    }

    private static func messageDate(_ message: TeamsNativeMessage?) -> Date? {
        guard let message else { return nil }
        for value in [message.originalArrivalTime, message.composeTime] {
            guard let value else { continue }
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fractional.date(from: value) { return date }
            let standard = ISO8601DateFormatter()
            if let date = standard.date(from: value) { return date }
        }
        if let milliseconds = message.id.flatMap(Int64.init) {
            return Date(timeIntervalSince1970: TimeInterval(milliseconds) / 1000)
        }
        return nil
    }

    private func trimmed(_ value: String?) -> String? {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch { throw ChatServiceError.unavailable("Failed to parse Teams native response: \(error.localizedDescription)") }
    }

    private static func errorDetail(_ data: Data) -> String {
        guard let text = String(data: data.prefix(500), encoding: .utf8), !text.isEmpty else { return "no details" }
        return text.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
    }
}

private struct TeamsAuthResponse: Decodable {
    let tokens: TeamsTokens
    let regionGtms: TeamsRegion
}

private struct TeamsTokens: Decodable { let skypeToken: String }
private struct TeamsRegion: Decodable { let chatService: URL }

private struct TeamsConversationList: Decodable {
    let conversations: [TeamsConversation]
}

private struct TeamsConversation: Decodable {
    let id: String
    let type: String?
    let members: [TeamsMember]?
    let threadProperties: TeamsThreadProperties?
    let properties: TeamsConversationProperties?
    let lastMessage: TeamsNativeMessage?

    enum CodingKeys: String, CodingKey {
        case id, type, members, threadProperties, properties, lastMessage
    }
}

private struct TeamsMember: Decodable {
    let id: String
    let friendlyName: String?
    let displayNameValue: String?

    var displayName: String? {
        let value = friendlyName ?? displayNameValue
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    enum CodingKeys: String, CodingKey {
        case id, mri
        case friendlyName = "friendlyname"
        case displayNameValue = "displayName"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id)
            ?? container.decode(String.self, forKey: .mri)
        friendlyName = try container.decodeIfPresent(String.self, forKey: .friendlyName)
        displayNameValue = try container.decodeIfPresent(String.self, forKey: .displayNameValue)
    }
}

private struct TeamsThreadProperties: Decodable {
    let topic: String?
    let uniqueRosterThread: String?
    let members: [TeamsMember]?

    enum CodingKeys: String, CodingKey {
        case topic, members
        case uniqueRosterThread = "uniquerosterthread"
    }
}

private struct TeamsConversationProperties: Decodable {
    let consumptionHorizon: String?

    enum CodingKeys: String, CodingKey {
        case consumptionHorizon = "consumptionhorizon"
    }
}

private struct TeamsMessageList: Decodable {
    let messages: [TeamsNativeMessage]
    let metadata: TeamsMessageMetadata

    enum CodingKeys: String, CodingKey {
        case messages
        case metadata = "_metadata"
    }
}

private struct TeamsMessageMetadata: Decodable {
    let backwardLink: String?
}

private struct TeamsNativeMessage: Decodable {
    let id: String?
    let from: String?
    let imDisplayName: String?
    let content: String?
    let messageType: String?
    let composeTime: String?
    let originalArrivalTime: String?
    let properties: TeamsMessageProperties?

    enum CodingKeys: String, CodingKey {
        case id, from, content, properties
        case imDisplayName = "imdisplayname"
        case messageType = "messagetype"
        case composeTime = "composetime"
        case originalArrivalTime = "originalarrivaltime"
    }
}

private struct TeamsMessageProperties: Decodable {
    let parentMessageID: Int64?

    enum CodingKeys: String, CodingKey {
        case parentMessageID = "parentMessageId"
    }
}
