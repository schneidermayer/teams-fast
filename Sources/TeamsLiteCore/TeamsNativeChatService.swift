import Foundation

/// Teams desktop chat. Authz supplies the account's regional endpoint and Skype token.
public actor TeamsNativeChatService: ChatService {
    public let profile: AccountProfile
    public let configuration: GraphClientConfiguration
    public nonisolated var isReadOnly: Bool { !configuration.allowSend }
    public nonisolated var supportsChannels: Bool { configuration.includeChannels }
    public nonisolated var canSendChannelMessages: Bool { supportsChannels && !isReadOnly }

    private struct Settings: Sendable {
        let chatService: URL
        let skypeToken: String
    }

    private let tokenProvider: any GraphTokenProvider
    private let transport: any HTTPTransport
    private var cachedSettings: Settings?
    private var history: [ChatID: MessageHistoryCursor] = [:]
    private var kindsByChat: [ChatID: ConversationKind] = [:]
    private var reactionKeys: [String: String] = [:]
    private var rosters: [ChatID: [UserID]] = [:]
    private var memberNames: [UserID: String] = [:]

    public init(
        profile: AccountProfile,
        configuration: GraphClientConfiguration,
        tokenProvider: any GraphTokenProvider,
        transport: any HTTPTransport = URLSessionHTTPTransport()
    ) {
        self.profile = profile
        memberNames[profile.userID] = profile.userDisplayName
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
        // A sparse roster can still be resolved from another conversation on the same account.
        rosters.removeAll(keepingCapacity: true)
        for chat in conversations {
            if !chat.roster.isEmpty { cacheRoster(chat) }
            if let id = userID(chat.lastMessage?.from), let name = trimmed(chat.lastMessage?.imDisplayName) {
                memberNames[id] = name
            }
        }
        return conversations.compactMap(mapConversation)
    }

    private func mapConversation(_ chat: TeamsConversation) -> Conversation? {
        guard !chat.id.isEmpty, !chat.id.hasPrefix("48:") else { return nil }
        let chatID = ChatID(chat.id)
        let kind = chat.kind
        kindsByChat[chatID] = kind
        guard kind != .channel || supportsChannels else { return nil }

        let message = chat.lastMessage
        let sender = userID(message?.from)
        let mine = sender == profile.userID
        let members = rosters[chatID] ?? []
        let others = members.filter { $0 != profile.userID }
        let topic = trimmed(chat.threadProperties?.topic) ?? trimmed(chat.threadProperties?.displayName)
        let senderName = trimmed(message?.imDisplayName)
        let peer: UserID?
        let title: String
        let subtitle: String?
        switch kind {
        case .direct:
            peer = others.first ?? directPeer(chat.id) ?? (mine ? nil : sender)
            let incoming = mine ? nil : senderName
            let fallback = [topic, incoming].compactMap { $0 }.first { $0 != profile.userDisplayName }
            title = peer.flatMap { memberNames[$0] } ?? fallback ?? "Direct Chat"
            subtitle = nil
        case .group:
            peer = nil
            let names = others.compactMap { memberNames[$0] }
            let roster = Conversation.groupTitle(names)
            let fallback = chat.isMeeting ? "Meeting chat" : "Group Chat"
            let lastSender = mine ? nil : senderName.map { "Group with \($0)" }
            title = topic ?? trimmed(roster) ?? lastSender ?? fallback
            subtitle = chat.isMeeting ? "Meeting chat" : (topic == nil ? nil : trimmed(roster))
        case .channel:
            peer = nil
            title = trimmed(chat.threadProperties?.topicThreadTopic) ?? topic ?? "Channel"
            subtitle = trimmed(chat.threadProperties?.spaceThreadTopic)
        }

        let preview = message?.text.map { body in
            let author = mine ? "You" : (kind == .direct ? nil : senderName)
            let prefix = author.map { "\($0): " } ?? ""
            return prefix + body.prefix(160).replacingOccurrences(of: "\n", with: " ")
        }
        let horizon = chat.properties?.consumptionHorizon?.split(separator: ";").first.flatMap { Int64($0) }
        let lastID = message?.id.flatMap { Int64($0.value) }
        let unread = if let horizon, let lastID {
            !mine && message?.isSystem == false && lastID > horizon
        } else { false }
        var result = Conversation(
            key: ConversationKey(accountID: profile.id, chatID: chatID),
            kind: kind, title: title, subtitle: subtitle,
            teamID: kind == .channel ? trimmed(chat.threadProperties?.groupId) : nil,
            participants: members.compactMap { memberNames[$0] },
            lastActivityAt: message?.date ?? .distantPast,
            unreadCount: unread ? 1 : 0, peerID: peer, preview: preview
        )
        if kind == .group && !chat.isMeeting && topic == nil && others.isEmpty { result.usesSenderNames = true }
        return result
    }

    // 1:1 IDs encode both participants as 19:<oid>_<oid>@unq.gbl.spaces.
    private func directPeer(_ id: String) -> UserID? {
        if id.hasPrefix("8:") { return userID(id) }
        guard id.hasPrefix("19:"), id.hasSuffix("@unq.gbl.spaces") else { return nil }
        let pair = id.dropFirst(3).dropLast("@unq.gbl.spaces".count).split(separator: "_").map(String.init)
        guard pair.count == 2, let mine = pair.firstIndex(where: { userID($0) == profile.userID }) else { return nil }
        return userID(pair[1 - mine])
    }

    private func cacheRoster(_ chat: TeamsConversation) {
        var seen: Set<UserID> = []
        rosters[ChatID(chat.id)] = chat.roster.compactMap { member in
            guard let id = userID(member.id) else { return nil }
            if let name = trimmed(member.displayName) { memberNames[id] = name }
            return seen.insert(id).inserted ? id : nil
        }
    }

    public func mentionCandidates(for destination: Destination) async throws -> [Mention] {
        try verifyAccount(destination.accountID)
        let chatID = destination.chatID
        if let peer = directPeer(chatID.rawValue) {
            rosters[chatID] = [peer]
        } else if rosters[chatID] == nil {
            let path = try conversationPath(chatID)
            let settings = try await settings()
            let url = try endpoint(settings.chatService, path, query: [("view", "msnp24Equivalent")])
            let (data, _) = try await send(url, settings: settings)
            let chat = try decode(TeamsConversation.self, from: data)
            guard chat.id == chatID.rawValue else { throw ChatServiceError.conversationNotFound(chatID) }
            cacheRoster(chat)
        }
        return (rosters[chatID] ?? []).filter { $0 != profile.userID }.map {
            Mention(userID: $0, displayName: memberNames[$0] ?? "")
        }
    }

    public func fetchMessages(
        for destination: Destination,
        limit: Int,
        before messageID: MessageID?
    ) async throws -> MessagePage {
        try verifyAccount(destination.accountID)
        let path = try conversationPath(destination.chatID) + "/messages"
        let next = messageID == nil ? nil : history[destination.chatID]?.next
        if messageID != nil && next == nil {
            return MessagePage(conversationKey: destination.conversationKey, messages: [], hasMore: false)
        }
        let settings = try await settings()
        let requestURL = try next ?? endpoint(settings.chatService, path, query: [
            ("view", "msnp24Equivalent|supportsMessageProperties"),
            ("pageSize", String(max(1, min(limit, 200)))),
            ("startTime", "1"),
        ])

        let (data, _) = try await send(requestURL, settings: settings)
        let response = try decode(TeamsMessageList.self, from: data)
        let messages = response.messages.compactMap { mapMessage($0, in: destination.chatID) }
            .sorted { $0.timestamp < $1.timestamp }
        if messageID != nil || history[destination.chatID] == nil {
            history[destination.chatID] = MessageHistoryCursor(next: Self.nextPage(response.metadata, after: requestURL))
        }
        return MessagePage(
            conversationKey: destination.conversationKey,
            messages: messages,
            hasMore: history[destination.chatID]?.next != nil
        )
    }

    public func sendReply(_ command: SendReplyCommand) async throws -> ChatMessage {
        let destination = command.destination
        try verifyWritable(destination)
        guard trimmed(command.body) != nil else { throw ChatServiceError.sendFailed("Enter a message.") }
        let path = try conversationPath(destination.chatID, replyingTo: destination.threadRootMessageID) + "/messages"
        let settings = try await settings()
        let url = try endpoint(settings.chatService, path)
        let payload = try TeamsOutgoingMessage(command, sender: profile.userDisplayName)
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
            parentMessageID: destination.threadRootMessageID, senderID: profile.userID,
            mentions: command.mentions.isEmpty ? nil : command.mentions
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
        let path = try conversationPath(destination.chatID) + "/messages/" + Self.pathSegment(command.messageID.rawValue)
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
            key: reactionKeys[command.emoji] ?? TeamsEmotion.keys[command.emoji] ?? command.emoji,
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

    private func userID(_ address: String?) -> UserID? {
        guard let part = address?.split(separator: "/").last else { return nil }
        let mri = part.removingPercentEncoding ?? String(part)
        let id = mri.hasPrefix("8:orgid:") ? String(mri.dropFirst("8:orgid:".count)) : mri
        guard !id.isEmpty else { return nil }
        if id.caseInsensitiveCompare(profile.userID.rawValue) == .orderedSame { return profile.userID }
        return UserID(UUID(uuidString: id)?.uuidString.lowercased() ?? id)
    }

    private func mapMessage(_ dto: TeamsNativeMessage, in chatID: ChatID) -> ChatMessage? {
        guard let id = dto.id?.value, let text = dto.text else { return nil }
        let sender = userID(dto.from)
        if let sender, let name = trimmed(dto.imDisplayName) { memberNames[sender] = name }
        let parent = trimmed(dto.properties?.parentMessageID?.value) ?? trimmed(dto.rootMessageId?.value)
        let mentions = dto.properties?.mentions.compactMap { mention -> Mention? in
            guard let id = userID(mention.mri), let name = trimmed(mention.displayName) ?? memberNames[id] else { return nil }
            return Mention(userID: id, displayName: name)
        } ?? []
        var message = ChatMessage(
            key: MessageKey(accountID: profile.id, chatID: chatID, messageID: MessageID(id)),
            senderName: sender.flatMap { memberNames[$0] } ?? trimmed(dto.imDisplayName) ?? "Unknown",
            isFromCurrentUser: sender == profile.userID,
            body: text,
            timestamp: dto.date ?? Date(),
            parentMessageID: parent == id || parent == "0" ? nil : parent.map(MessageID.init),
            senderID: sender, mentions: mentions.isEmpty ? nil : mentions
        )
        for emotion in dto.properties?.emotions ?? [] {
            guard let emoji = emotion.emoji else { continue }
            reactionKeys[emoji] = emotion.key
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

    private func conversationPath(_ chatID: ChatID, replyingTo root: MessageID? = nil) throws -> String {
        var id = chatID.rawValue
        guard !id.hasPrefix("48:") else { throw ChatServiceError.conversationNotFound(chatID) }
        let isChannel = kindsByChat[chatID].map { $0 == .channel }
            ?? ((id.hasSuffix("@thread.tacv2") || id.hasSuffix("@thread.skype")) && !id.contains("meeting_"))
        if isChannel {
            guard configuration.includeChannels else { throw ChatServiceError.conversationNotFound(chatID) }
            if let root { id += ";messageid=\(root.rawValue)" }
        } else if root != nil {
            throw ChatServiceError.sendFailed("Only channel messages support threaded replies.")
        }
        return try "/v1/users/ME/conversations/\(Self.pathSegment(id))"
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

    private func verifyAccount(_ accountID: AccountID) throws {
        try Task.checkCancellation()
        guard accountID == profile.id else {
            throw ChatServiceError.unavailable("Account mismatch for Teams native service.")
        }
    }

    private func settings() async throws -> Settings {
        if let cachedSettings { return cachedSettings }
        let url = URL(string: "https://teams.microsoft.com/api/authsvc/v1.0/authz")!
        var request = try await teamsRequest(url, method: "POST")
        request.setValue("maglev", forHTTPHeaderField: "x-ms-client-type")
        request.setValue("TokenRefresh", forHTTPHeaderField: "ms-teams-authz-type")
        request.setValue("true", forHTTPHeaderField: "claimschallengecapable")
        request.setValue(UUID().uuidString.lowercased(), forHTTPHeaderField: "x-ms-request-id")
        request.setValue(UUID().uuidString.lowercased(), forHTTPHeaderField: "clientrequestid")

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

    private func teamsRequest(_ url: URL, method: String) async throws -> URLRequest {
        let token = try await tokenProvider.accessToken(for: profile.id)
        try Task.checkCancellation()
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(EntraOAuthConfiguration.microsoftTeamsUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("50/26113008715", forHTTPHeaderField: "x-ms-client-version")
        request.setValue("True", forHTTPHeaderField: "x-ms-migration")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private func send(
        _ url: URL, settings: Settings, method: String = "GET", body: Data? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        var request = try await teamsRequest(url, method: method)
        request.setValue("skypetoken=\(settings.skypeToken)", forHTTPHeaderField: "Authentication")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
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

    var roster: [TeamsMember] { members ?? threadProperties?.members ?? [] }
    var isMeeting: Bool {
        id.contains("meeting_") || threadProperties?.productThreadType?.lowercased() == "meeting" ||
            threadProperties?.threadType?.lowercased() == "meeting"
    }

    var kind: ConversationKind {
        let product = threadProperties?.productThreadType?.lowercased()
        let thread = threadProperties?.threadType?.lowercased()
        if isMeeting { return .group }
        if product?.contains("channel") == true || product == "teamsteam" || thread == "channel" { return .channel }
        if product == "oneonone" || threadProperties?.uniqueRosterThread == true { return .direct }
        if id.hasSuffix("@unq.gbl.spaces") || id.hasPrefix("8:") { return .direct }
        if product == "chat" || product == "group" || product == "groupchat" || thread == "chat" || thread == "group" { return .group }
        if threadProperties?.groupId != nil || id.hasSuffix("@thread.tacv2") || id.hasSuffix("@thread.skype") { return .channel }
        if id.hasSuffix("@thread.v2") || roster.count > 2 { return .group }
        return type?.lowercased() == "conversation" ? .direct : .group
    }
}

private struct TeamsMember: Decodable {
    let id: String
    let displayName: String?

    enum CodingKeys: String, CodingKey { case id, mri, friendlyname, displayName }

    init(from decoder: Decoder) throws {
        if let address = try? decoder.singleValueContainer().decode(String.self) {
            id = address
            displayName = nil
            return
        }
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decodeIfPresent(String.self, forKey: .mri) ?? fields.decode(String.self, forKey: .id)
        displayName = try fields.decodeIfPresent(String.self, forKey: .displayName)
            ?? fields.decodeIfPresent(String.self, forKey: .friendlyname)
    }
}

private struct TeamsThreadProperties: Decodable {
    let topic: String?
    let topicThreadTopic: String?
    let spaceThreadTopic: String?
    let displayName: String?
    let groupId: String?
    let productThreadType: String?
    let threadType: String?
    let uniqueRosterThread: Bool
    let members: [TeamsMember]?

    enum CodingKeys: String, CodingKey {
        case topic, topicThreadTopic, spaceThreadTopic, members, displayName, groupId, productThreadType, threadType
        case uniqueRosterThread = "uniquerosterthread"
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        topic = try fields.decodeIfPresent(String.self, forKey: .topic)
        topicThreadTopic = try fields.decodeIfPresent(String.self, forKey: .topicThreadTopic)
        spaceThreadTopic = try fields.decodeIfPresent(String.self, forKey: .spaceThreadTopic)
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

    var isSystem: Bool {
        guard let messageType else { return false }
        return messageType.hasPrefix("ThreadActivity/") || messageType.hasPrefix("Event/") || messageType.hasPrefix("Control/")
    }

    var text: String? {
        guard !isSystem, let content else { return nil }
        let value = messageType == "Text" ? content : GraphChatService.stripHTML(content, chat: true)
        return value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : value
    }

    var date: Date? {
        for value in [originalArrivalTime, composeTime].compactMap({ $0 }) {
            if let date = try? Date(value, strategy: .iso8601.time(includingFractionalSeconds: true)) { return date }
            if let date = try? Date(value, strategy: .iso8601) { return date }
        }
        guard let id, let ms = Int64(id.value) else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
    }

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
    let mentions: [TeamsMention]

    enum CodingKeys: String, CodingKey {
        case parentMessageID = "parentMessageId"
        case emotions, mentions
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        parentMessageID = try fields.decodeIfPresent(TeamsMessageIdentifier.self, forKey: .parentMessageID)
        // Both properties may arrive as embedded JSON strings.
        func list<T: Decodable>(_ key: CodingKeys) -> [T] {
            if let json = try? fields.decode(String.self, forKey: key) {
                return (try? JSONDecoder().decode([T].self, from: Data(json.utf8))) ?? []
            }
            return (try? fields.decode([T].self, forKey: key)) ?? []
        }
        emotions = list(.emotions)
        mentions = list(.mentions)
    }
}

private struct TeamsMention: Decodable {
    let mri: String?
    let displayName: String?
}

private struct TeamsEmotion: Decodable {
    let key: String
    let users: [TeamsMember]

    static let keys = [
        "👍": "like", "❤️": "heart", "🎉": "1f389_partypopper", "👀": "1f440_eyes",
        "🚀": "launch", "🙏": "praying", "😂": "laugh", "😮": "surprised",
        "😢": "sad", "😠": "angry", "👏": "clap", "👎": "dislike",
        "🍀": "goodluck", "🤒": "ill", "😭": "cry", "🙌": "handsinair",
        "🤞": "crossedfingers", "✋": "highfive", "👋": "hi", "🤝": "handshake",
        "🙂": "smile", "😁": "grin", "😉": "wink", "🤔": "thinking",
        "😊": "blush", "🤗": "hug", "🤦": "facepalm", "😎": "cool",
    ]

    var emoji: String? {
        if key.count == 1, key.unicodeScalars.first?.properties.isEmoji == true { return key }
        let parts = key.components(separatedBy: "-tone")
        let name = parts[0]
        var symbol: String
        if let named = Self.keys.first(where: { $0.value == name }) {
            symbol = named.key
        } else if let separator = name.firstIndex(of: "_"),
                  let code = UInt32(name[..<separator], radix: 16),
                  let scalar = Unicode.Scalar(code), scalar.properties.isEmoji {
            symbol = String(scalar)
        } else {
            return nil
        }
        if parts.count == 2, let tone = UInt32(parts[1]), (1...5).contains(tone),
           let scalar = Unicode.Scalar(0x1F3FA + tone) { symbol.unicodeScalars.append(scalar) }
        return symbol
    }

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
    let messagetype: String
    let contenttype = "text"
    let imdisplayname: String
    let clientmessageid = String(Int64.random(in: 1...Int64.max))
    let properties: [String: String]?

    init(_ command: SendReplyCommand, sender: String) throws {
        imdisplayname = sender
        let mentions = command.mentions
        if mentions.isEmpty {
            content = command.body
            messagetype = "Text"
            properties = nil
        } else {
            messagetype = "RichText/Html"
            content = mentions.htmlBody(command.body, native: true)
            let entries: [[String: Any]] = mentions.enumerated().map { index, mention in
                let id = mention.userID.rawValue
                return [
                    "@type": "http://schema.skype.com/Mention", "itemid": index, "mentionType": "person",
                    "mri": id.hasPrefix("8:") ? id : "8:orgid:" + id, "displayName": mention.displayName
                ]
            }
            let json = try JSONSerialization.data(withJSONObject: entries)
            properties = ["mentions": String(decoding: json, as: UTF8.self)]
        }
    }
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
