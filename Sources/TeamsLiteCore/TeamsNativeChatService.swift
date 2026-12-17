import Foundation

/// Teams desktop chat transport. Microsoft issues an AAD token for
/// api.spaces.skype.com, then authz returns the regional chat service and a
/// Skype token. Both tokens stay scoped to this account and the returned host.
public actor TeamsNativeChatService: ChatService {
    public let profile: AccountProfile
    public let configuration: GraphClientConfiguration
    public nonisolated var isReadOnly: Bool { !configuration.allowSend }
    public nonisolated var supportsChannels: Bool { configuration.includeChannels }
    public nonisolated var canSendChannelMessages: Bool { supportsChannels && !isReadOnly }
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
    private var kindsByChat: [ChatID: ConversationKind] = [:]
    private var memberNames: [UserID: String] = [:]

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
        var url = try endpoint(
            settings.chatService,
            "/v1/users/ME/conversations",
            query: [("view", "msnp24Equivalent"), ("pageSize", "200")]
        )
        var visited: Set<URL> = []
        var seen: Set<String> = []
        var conversations: [TeamsConversation] = []
        while visited.insert(url).inserted {
            let (data, _) = try await send(url, settings: settings)
            let response = try decode(TeamsConversationList.self, from: data)
            conversations += response.conversations.filter { seen.insert($0.id).inserted }
            guard let next = Self.nextPage(response.metadata, after: url) else { break }
            url = next
        }
        let now = Date()

        return conversations.compactMap { conversation in
            // Virtual feeds such as 48:notifications are not writable conversations.
            guard !conversation.id.isEmpty, !conversation.id.hasPrefix("48:") else { return nil }
            let properties = conversation.threadProperties
            let members = conversation.members ?? properties?.members ?? []
            let chatID = ChatID(conversation.id)
            let kind = conversation.kind
            kindsByChat[chatID] = kind
            guard kind != .channel || configuration.includeChannels else { return nil }
            for member in members {
                if let id = userID(member.id), let name = member.displayName { memberNames[id] = name }
            }
            let participants = members.compactMap(\.displayName)
            let otherNames = members.filter { userID($0.id) != profile.userID }.compactMap(\.displayName)
            let topic = trimmed(properties?.topic)
            let title: String
            if let topic {
                title = topic
            } else if kind == .channel {
                title = trimmed(properties?.displayName) ?? "Channel"
            } else if kind == .direct {
                title = otherNames.first ?? trimmed(conversation.lastMessage?.imDisplayName) ?? "Direct Chat"
            } else if otherNames.isEmpty {
                let lastSender = userID(conversation.lastMessage?.from) == profile.userID
                    ? nil : trimmed(conversation.lastMessage?.imDisplayName)
                title = lastSender.map { "Group with \($0)" } ?? "Group Chat"
            } else if otherNames.count <= 3 {
                title = otherNames.joined(separator: ", ")
            } else {
                title = "\(otherNames.prefix(3).joined(separator: ", ")) +\(otherNames.count - 3)"
            }

            let activity = Self.messageDate(conversation.lastMessage) ?? now
            let lastMessageID = conversation.lastMessage?.id.flatMap { Int64($0.value) }
            let readHorizon = conversation.properties?.consumptionHorizon?
                .split(separator: ";").first.flatMap { Int64($0) }
            let fromCurrentUser = userID(conversation.lastMessage?.from) == profile.userID
            let unread: Int
            if fromCurrentUser {
                unread = 0
            } else if let lastMessageID {
                unread = readHorizon.map { lastMessageID > $0 ? 1 : 0 } ?? 1
            } else {
                unread = 0
            }

            return Conversation(
                key: ConversationKey(accountID: profile.id, chatID: chatID),
                kind: kind,
                title: title,
                subtitle: kind == .direct ? "oneOnOne" : kind.rawValue,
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
        let path = try messagesPath(destination.chatID)
        let settings = try await settings()
        let requestURL: URL
        if messageID != nil {
            guard let next = nextLinkByChat[destination.chatID] else {
                return MessagePage(conversationKey: destination.conversationKey, messages: [], hasMore: false)
            }
            requestURL = next
        } else {
            requestURL = try endpoint(
                settings.chatService, path,
                query: [
                    ("view", "msnp24Equivalent|supportsMessageProperties"),
                    ("pageSize", String(max(1, min(limit, 200)))),
                    ("startTime", "1"),
                ]
            )
        }

        let (data, _) = try await send(requestURL, settings: settings)
        let response = try decode(TeamsMessageList.self, from: data)
        let messages = response.messages.compactMap { mapMessage($0, in: destination.chatID) }
            .sorted { $0.timestamp < $1.timestamp }
        nextLinkByChat[destination.chatID] = Self.nextPage(response.metadata, after: requestURL)
        return MessagePage(
            conversationKey: destination.conversationKey,
            messages: messages,
            hasMore: nextLinkByChat[destination.chatID] != nil
        )
    }

    public func sendReply(_ command: SendReplyCommand) async throws -> ChatMessage {
        let destination = command.destination
        try verifyWritable(destination)
        guard trimmed(command.body) != nil else { throw ChatServiceError.sendFailed("Enter a message.") }
        let path = try messagesPath(destination.chatID, replyingTo: destination.threadRootMessageID)
        let settings = try await settings()
        let url = try endpoint(settings.chatService, path)
        let payload = TeamsOutgoingMessage(content: command.body, imdisplayname: profile.userDisplayName)
        let (data, response) = try await send(url, settings: settings, method: "POST", body: JSONEncoder().encode(payload))
        let receipt = try? JSONDecoder().decode(TeamsMessageReceipt.self, from: data)
        let locationID = response.value(forHTTPHeaderField: "Location").flatMap(URL.init(string:))?.lastPathComponent
        // A successful POST usually returns only OriginalArrivalTime, the server message ID in ms.
        guard let id = trimmed(receipt?.id?.value) ?? receipt?.arrival?.value ?? trimmed(locationID) else {
            throw ChatServiceError.sendFailed("Teams accepted the message without returning its ID. Refresh before retrying.")
        }
        let milliseconds = Int64(receipt?.arrival?.value ?? id)
        return ChatMessage(
            key: MessageKey(accountID: profile.id, chatID: destination.chatID, messageID: MessageID(id)),
            senderName: profile.userDisplayName,
            isFromCurrentUser: true,
            body: command.body,
            timestamp: milliseconds.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000) } ?? Date(),
            parentMessageID: destination.threadRootMessageID
        )
    }

    public func toggleReaction(_ command: ToggleReactionCommand) async throws -> ChatMessage {
        let destination = command.destination
        try verifyWritable(destination)
        let key = MessageKey(accountID: profile.id, chatID: destination.chatID, messageID: command.messageID)
        guard command.reactor.userID == profile.userID,
              destination.targetMessageID == nil || destination.targetMessageID == command.messageID,
              command.snapshot == nil || command.snapshot?.key == key else {
            throw ChatServiceError.unavailable("Reaction does not match the current account and message.")
        }
        let path = try messagesPath(destination.chatID) + "/" + Self.pathSegment(command.messageID.rawValue)
        let settings = try await settings()
        var message: ChatMessage
        if let snapshot = command.snapshot {
            message = snapshot
        } else {
            let url = try endpoint(settings.chatService, path)
            let (data, _) = try await send(url, settings: settings)
            guard let fetched = mapMessage(try decode(TeamsNativeMessage.self, from: data), in: destination.chatID),
                  fetched.key == key else { throw ChatServiceError.messageNotFound(command.messageID) }
            message = fetched
        }
        let adding = !message.hasReaction(command.emoji, from: profile.userID)
        let emotion = TeamsEmotionChange(
            key: Self.emotionKeys[command.emoji] ?? command.emoji,
            value: adding ? Int64(Date().timeIntervalSince1970 * 1000) : nil
        )
        let url = try endpoint(settings.chatService, path + "/properties", query: [("name", "emotions")])
        _ = try await send(
            url, settings: settings, method: adding ? "PUT" : "DELETE",
            body: JSONEncoder().encode(["emotions": emotion])
        )
        message.setReaction(command.emoji, from: command.reactor, isAdded: adding)
        return message
    }

    private static let emotionKeys = [
        "👍": "like", "❤️": "heart", "🎉": "1f389_partypopper", "👀": "1f440_eyes",
        "🚀": "launch", "🙏": "praying", "😂": "laugh", "😮": "surprised",
        "😢": "sad", "😠": "angry", "👏": "clap", "👎": "dislike",
    ]

    private func userID(_ address: String?) -> UserID? {
        guard let mri = address?.split(separator: "/").last else { return nil }
        let id = mri.hasPrefix("8:orgid:") ? String(mri.dropFirst("8:orgid:".count)) : String(mri)
        guard !id.isEmpty else { return nil }
        return id.caseInsensitiveCompare(profile.userID.rawValue) == .orderedSame ? profile.userID : UserID(id)
    }

    private func mapMessage(_ dto: TeamsNativeMessage, in chatID: ChatID) -> ChatMessage? {
        guard let id = dto.id?.value, let content = dto.content,
              dto.messageType?.hasPrefix("ThreadActivity/") != true,
              dto.messageType?.hasPrefix("Event/") != true,
              dto.messageType?.hasPrefix("Control/") != true else { return nil }
        let text = dto.messageType == "Text" ? content : GraphChatService.stripHTML(content)
        guard trimmed(text) != nil else { return nil }
        let sender = userID(dto.from)
        let parent = trimmed(dto.properties?.parentMessageID?.value) ?? trimmed(dto.rootMessageId?.value)
        var message = ChatMessage(
            key: MessageKey(accountID: profile.id, chatID: chatID, messageID: MessageID(id)),
            senderName: trimmed(dto.imDisplayName) ?? sender.flatMap { memberNames[$0] } ?? "Unknown",
            isFromCurrentUser: sender == profile.userID,
            body: text,
            timestamp: Self.messageDate(dto) ?? Date(),
            parentMessageID: parent == id || parent == "0" ? nil : parent.map(MessageID.init)
        )
        for emotion in dto.properties?.emotions ?? [] {
            let emoji = Self.emotionKeys.first { $0.value == emotion.key }?.key ?? emotion.key
            for member in emotion.users {
                guard let user = userID(member.id) else { continue }
                let name = user == profile.userID ? profile.userDisplayName : member.displayName ?? memberNames[user] ?? "Unknown"
                let reactor = ReactionReactor(userID: user, displayName: name)
                message.setReaction(emoji, from: reactor, isAdded: true)
            }
        }
        return message
    }

    private func verifyWritable(_ destination: Destination) throws {
        try verifyAccount(destination.accountID)
        guard configuration.allowSend else {
            throw ChatServiceError.readOnlyMode("Sending and reactions are disabled for this account.")
        }
    }

    private func messagesPath(_ chatID: ChatID, replyingTo root: MessageID? = nil) throws -> String {
        var id = chatID.rawValue
        guard !id.hasPrefix("48:") else { throw ChatServiceError.conversationNotFound(chatID) }
        let isChannel = kindsByChat[chatID].map { $0 == .channel }
            ?? (id.hasSuffix("@thread.tacv2") && !id.contains("meeting_"))
        if isChannel {
            guard configuration.includeChannels else { throw ChatServiceError.conversationNotFound(chatID) }
            if let root { id += ";messageid=\(root.rawValue)" }
        } else if root != nil {
            throw ChatServiceError.sendFailed("Only channel messages support threaded replies.")
        }
        return try "/v1/users/ME/conversations/\(Self.pathSegment(id))/messages"
    }

    private static func pathSegment(_ id: String) throws -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        guard !id.isEmpty, id != ".", id != "..", let encoded = id.addingPercentEncoding(withAllowedCharacters: allowed)
        else { throw ChatServiceError.unavailable("Invalid Teams identifier.") }
        return encoded
    }

    private static func nextPage(_ metadata: TeamsMessageMetadata?, after current: URL) -> URL? {
        guard let link = metadata?.backwardLink, let next = URL(string: link),
              next != current, isTrustedTeamsURL(next), next.host == current.host,
              next.port == current.port, next.path == current.path else { return nil }
        return next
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

    private func send(
        _ url: URL, settings: Settings, method: String = "GET", body: Data? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        let token = try await tokenProvider.accessToken(for: profile.id)
        try Task.checkCancellation()
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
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
        return (data, response)
    }

    private func endpoint(_ base: URL, _ path: String, query: [(String, String)] = []) throws -> URL {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw ChatServiceError.unavailable("Invalid Teams chat URL.")
        }
        if components.percentEncodedPath.hasSuffix("/") { components.percentEncodedPath.removeLast() }
        components.percentEncodedPath += path
        components.queryItems = query.isEmpty ? nil : query.map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let url = components.url else { throw ChatServiceError.unavailable("Invalid Teams chat URL.") }
        return url
    }

    private static func isTrustedTeamsURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil else { return false }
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
        if let milliseconds = message.id.flatMap({ Int64($0.value) }) {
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
    let metadata: TeamsMessageMetadata?

    enum CodingKeys: String, CodingKey {
        case conversations
        case metadata = "_metadata"
    }
}

private struct TeamsConversation: Decodable {
    let id: String
    let type: String?
    let members: [TeamsMember]?
    let threadProperties: TeamsThreadProperties?
    let properties: TeamsConversationProperties?
    let lastMessage: TeamsNativeMessage?

    var kind: ConversationKind {
        let product = threadProperties?.productThreadType?.lowercased()
        let thread = threadProperties?.threadType?.lowercased()
        if product?.contains("channel") == true || product == "teamsteam" || thread == "channel" { return .channel }
        if product == "oneonone" || threadProperties?.uniqueRosterThread == true { return .direct }
        if product == "meeting" || id.contains("meeting_") { return .group }
        if id.hasSuffix("@unq.gbl.spaces") || id.hasPrefix("8:") { return .direct }
        if product == "chat" || product == "group" || product == "groupchat" || thread == "chat" || thread == "group" { return .group }
        if threadProperties?.groupId != nil || id.hasSuffix("@thread.tacv2") { return .channel }
        if id.hasSuffix("@thread.v2") || (members ?? threadProperties?.members ?? []).count > 2 { return .group }
        return type?.lowercased() == "conversation" ? .direct : .group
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
        if let address = try? decoder.singleValueContainer().decode(String.self) {
            id = address
            friendlyName = nil
            displayNameValue = nil
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id)
            ?? container.decode(String.self, forKey: .mri)
        friendlyName = try container.decodeIfPresent(String.self, forKey: .friendlyName)
        displayNameValue = try container.decodeIfPresent(String.self, forKey: .displayNameValue)
    }
}

private struct TeamsThreadProperties: Decodable {
    let topic: String?
    let displayName: String?
    let groupId: String?
    let productThreadType: String?
    let threadType: String?
    let uniqueRosterThread: Bool
    let members: [TeamsMember]?

    enum CodingKeys: String, CodingKey {
        case topic, members, displayName, groupId, productThreadType, threadType
        case uniqueRosterThread = "uniquerosterthread"
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        topic = try fields.decodeIfPresent(String.self, forKey: .topic)
        displayName = try fields.decodeIfPresent(String.self, forKey: .displayName)
        groupId = try fields.decodeIfPresent(String.self, forKey: .groupId)
        productThreadType = try fields.decodeIfPresent(String.self, forKey: .productThreadType)
        threadType = try fields.decodeIfPresent(String.self, forKey: .threadType)
        uniqueRosterThread = (try? fields.decode(Bool.self, forKey: .uniqueRosterThread))
            ?? ((try? fields.decode(String.self, forKey: .uniqueRosterThread))?.lowercased() == "true")
        members = try fields.decodeIfPresent([TeamsMember].self, forKey: .members)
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
    let metadata: TeamsMessageMetadata?

    enum CodingKeys: String, CodingKey {
        case messages
        case metadata = "_metadata"
    }
}

private struct TeamsMessageMetadata: Decodable {
    let backwardLink: String?
}

private struct TeamsNativeMessage: Decodable {
    let id: TeamsMessageIdentifier?
    let rootMessageId: TeamsMessageIdentifier?
    let from: String?
    let imDisplayName: String?
    let content: String?
    let messageType: String?
    let composeTime: String?
    let originalArrivalTime: String?
    let properties: TeamsMessageProperties?

    enum CodingKeys: String, CodingKey {
        case id, from, content, properties, rootMessageId
        case imDisplayName = "imdisplayname"
        case messageType = "messagetype"
        case composeTime = "composetime"
        case originalArrivalTime = "originalarrivaltime"
    }
}

private struct TeamsMessageProperties: Decodable {
    let parentMessageID: TeamsMessageIdentifier?
    let emotions: [TeamsEmotion]

    enum CodingKeys: String, CodingKey {
        case parentMessageID = "parentMessageId"
        case emotions
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        parentMessageID = try fields.decodeIfPresent(TeamsMessageIdentifier.self, forKey: .parentMessageID)
        // Some chats return a JSON string nested inside the properties object.
        if let json = try? fields.decode(String.self, forKey: .emotions) {
            emotions = (try? JSONDecoder().decode([TeamsEmotion].self, from: Data(json.utf8))) ?? []
        } else {
            emotions = (try? fields.decode([TeamsEmotion].self, forKey: .emotions)) ?? []
        }
    }
}

private struct TeamsEmotion: Decodable {
    let key: String
    let users: [TeamsMember]

    enum CodingKeys: String, CodingKey { case key, users }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        key = try fields.decode(String.self, forKey: .key)
        if let list = try fields.decodeIfPresent([TeamsMember].self, forKey: .users) {
            users = list
        } else {
            users = [try TeamsMember(from: decoder)]
        }
    }
}

private struct TeamsMessageIdentifier: Decodable {
    let value: String

    init(from decoder: Decoder) throws {
        let field = try decoder.singleValueContainer()
        if let id = try? field.decode(String.self) {
            value = id
        } else {
            value = String(try field.decode(Int64.self))
        }
    }
}

private struct TeamsOutgoingMessage: Encodable {
    let content: String
    let messagetype = "Text"
    let contenttype = "text"
    let imdisplayname: String
    // The native chat service requires a decimal string.
    let clientmessageid = String(Int64.random(in: 1...Int64.max))
}

private struct TeamsMessageReceipt: Decodable {
    let id: TeamsMessageIdentifier?
    let arrival: TeamsMessageIdentifier?

    enum CodingKeys: String, CodingKey {
        case id
        case arrival = "OriginalArrivalTime"
    }
}

private struct TeamsEmotionChange: Encodable {
    let key: String
    let value: Int64?
}
