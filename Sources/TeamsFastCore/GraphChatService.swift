import Foundation

public struct GraphClientConfiguration: Equatable, Sendable, Codable {
    public let clientID: String
    public let tenantID: String
    public let scopes: [String]
    public let allowSend: Bool
    public let includeCalendar: Bool
    public let includeMail: Bool
    public let includeChannels: Bool
    public let usesNativeTeamsChat: Bool
    public let baseURL: URL

    public init(
        clientID: String,
        tenantID: String,
        scopes: [String]? = nil,
        allowSend: Bool = false,
        includeCalendar: Bool? = nil,
        includeMail: Bool? = nil,
        includeChannels: Bool? = nil,
        usesNativeTeamsChat: Bool? = nil,
        baseURL: URL = URL(string: "https://graph.microsoft.com/v1.0")!
    ) {
        self.clientID = clientID
        self.tenantID = tenantID
        let scopes = scopes ?? (allowSend ? ["Chat.Read", "ChatMessage.Send"] : ["Chat.Read"])
        self.scopes = scopes
        self.allowSend = allowSend
        self.includeCalendar = includeCalendar ?? scopes.contains {
            let scope = $0.lowercased()
            return scope.hasSuffix("/.default") && scope.contains("graph.microsoft.com") || scope.split(separator: "/").last?.hasPrefix("calendars.") == true
        }
        self.includeMail = includeMail ?? scopes.contains {
            let scope = $0.lowercased()
            return scope.hasSuffix("/.default") && scope.contains("graph.microsoft.com") || scope.split(separator: "/").last?.hasPrefix("mail.") == true
        }
        self.includeChannels = includeChannels ?? scopes.contains {
            $0.split(separator: "/").last?.lowercased() == "channelmessage.read.all"
        }
        self.usesNativeTeamsChat = usesNativeTeamsChat ?? scopes.contains { $0.lowercased().contains("api.spaces.skype.com") }
        self.baseURL = baseURL
    }

    private func allows(_ permission: String) -> Bool {
        usesNativeTeamsChat || scopes.contains {
            $0.lowercased() == "https://graph.microsoft.com/.default" ||
                $0.split(separator: "/").last?.lowercased() == permission.lowercased()
        }
    }

    private func allowsWrite(_ permission: String) -> Bool { allowSend && allows(permission) }
    var canReadPresence: Bool { allows("Presence.Read.All") }
    var canReadOwnPresence: Bool { canReadPresence || allows("Presence.Read") || allows("Presence.ReadWrite") }
    public var canKeepGreen: Bool { allowsWrite("Presence.ReadWrite") }

    public var canSendChatMessages: Bool { allowsWrite("ChatMessage.Send") || allowsWrite("Chat.ReadWrite") }
    var canMarkChatRead: Bool { allowsWrite("Chat.ReadWrite") }
    public var canEditCalendar: Bool { includeCalendar && allowsWrite("Calendars.ReadWrite") }
    public var canEditMail: Bool { includeMail && allowsWrite("Mail.ReadWrite") }
    public var canSendMail: Bool { includeMail && allowsWrite("Mail.Send") }
    public var canSendChannelMessages: Bool { includeChannels && allowsWrite("ChannelMessage.Send") }

    private enum CodingKeys: String, CodingKey {
        case clientID, tenantID, scopes, allowSend, includeCalendar, includeMail, includeChannels, usesNativeTeamsChat, baseURL
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let scopes = try container.decode([String].self, forKey: .scopes)
        let clientID = try container.decode(String.self, forKey: .clientID)
        // Migrate only native sign-ins created before feature switches existed.
        let native = try container.decodeIfPresent(Bool.self, forKey: .usesNativeTeamsChat)
        let allowSend = try container.decodeIfPresent(Bool.self, forKey: .allowSend) ?? false
        let calendar = try container.decodeIfPresent(Bool.self, forKey: .includeCalendar)
        let mail = try container.decodeIfPresent(Bool.self, forKey: .includeMail)
        let legacyNative = native == true && !container.contains(.includeChannels) &&
            !allowSend && calendar == false && mail == false &&
            clientID.lowercased() == EntraOAuthConfiguration.microsoftTeamsClientID &&
            scopes.contains("https://api.spaces.skype.com/.default")
        self.init(
            clientID: clientID,
            tenantID: try container.decode(String.self, forKey: .tenantID),
            scopes: scopes,
            allowSend: legacyNative || allowSend,
            includeCalendar: legacyNative ? true : calendar,
            includeMail: legacyNative ? true : mail,
            includeChannels: legacyNative ? true : try container.decodeIfPresent(Bool.self, forKey: .includeChannels),
            usesNativeTeamsChat: native,
            baseURL: try container.decode(URL.self, forKey: .baseURL)
        )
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

public enum GraphTokenResource: Sendable {
    case graph, presence
}

public protocol GraphTokenProvider: Sendable {
    func accessToken(for accountID: AccountID) async throws -> String
    func accessToken(for accountID: AccountID, resource: GraphTokenResource) async throws -> String
}

public extension GraphTokenProvider {
    func accessToken(for accountID: AccountID, resource: GraphTokenResource) async throws -> String {
        try await accessToken(for: accountID)
    }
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

// A cursor with no next link marks the end of history, even after a refresh.
struct MessageHistoryCursor {
    let next: URL?
}

public actor GraphChatService: ChatService {
    public let profile: AccountProfile
    public let configuration: GraphClientConfiguration

    public nonisolated var isReadOnly: Bool { !configuration.canSendChatMessages }
    public nonisolated var supportsCalendar: Bool { configuration.includeCalendar }
    public nonisolated var supportsMail: Bool { configuration.includeMail }
    public nonisolated var supportsChannels: Bool { configuration.includeChannels }
    public nonisolated var canEditCalendar: Bool { configuration.canEditCalendar }
    public nonisolated var canEditMail: Bool { configuration.canEditMail }
    public nonisolated var canSendMail: Bool { configuration.canSendMail }
    public nonisolated var canSendChannelMessages: Bool { configuration.canSendChannelMessages }

    private let nativeChat: TeamsNativeChatService?
    private var contacts: [String: VerifiedGraphUser] = [:]

    private let tokenProvider: any GraphTokenProvider
    private let transport: any HTTPTransport
    private var history: [ChatID: MessageHistoryCursor] = [:]

    public init(
        profile: AccountProfile,
        configuration: GraphClientConfiguration,
        tokenProvider: any GraphTokenProvider,
        nativeChat: TeamsNativeChatService? = nil,
        transport: any HTTPTransport = URLSessionHTTPTransport()
    ) {
        self.profile = profile
        self.configuration = configuration
        self.tokenProvider = tokenProvider
        self.nativeChat = nativeChat
        self.transport = transport
    }

    // MARK: - Chat

    public func listConversations(
        accountID: AccountID,
        sessionGeneration: SessionGeneration
    ) async throws -> [Conversation] {
        try verifyAccount(accountID)
        if let nativeChat {
            let chats = try await nativeChat.listConversations(accountID: accountID, sessionGeneration: sessionGeneration)
            return await resolveDirectChats(chats)
        }
        let url = try endpoint(["me", "chats"], query: [("$top", "50"), ("$expand", "members,lastMessagePreview")])
        let chats = try await listAll(GraphChatDTO.self, url: url)
        let now = Date()
        var seen = Set<String>()

        return chats.compactMap { dto in
            guard seen.insert(dto.id).inserted else { return nil }
            let kind: ConversationKind = dto.chatType?.lowercased() == "oneonone" ? .direct : .group
            let members = dto.members ?? []
            let participants = members.compactMap { trimmed($0.displayName) }
            let others = members.filter { !isCurrentUser($0.userId) }
            let otherMembers = others.compactMap { trimmed($0.displayName) }

            let title: String
            if let topic = trimmed(dto.topic) {
                title = topic
            } else if kind == .direct {
                title = otherMembers.first ?? participants.first ?? "Direct Chat"
            } else {
                let names = otherMembers.isEmpty ? participants : otherMembers
                title = names.isEmpty ? "Group Chat" : Conversation.groupTitle(names)
            }

            let last = dto.lastMessagePreview
            let updatedDate = Self.parseISO8601(last?.createdDateTime) ?? Self.parseISO8601(dto.lastUpdatedDateTime)
            let activityDate = updatedDate ?? Self.parseISO8601(dto.createdDateTime) ?? now
            let mine = isCurrentUser(last?.from?.user?.id)
            let visible = last?.isDeleted != true && last?.messageType?.lowercased() != "systemeventmessage"
            let unreadCount: Int
            if visible, !mine, let updatedDate,
               let lastRead = Self.parseISO8601(dto.viewpoint?.lastMessageReadDateTime), updatedDate > lastRead {
                unreadCount = 1
            } else {
                unreadCount = 0
            }

            return Conversation(
                key: ConversationKey(accountID: profile.id, chatID: ChatID(dto.id)),
                kind: kind,
                title: title,
                subtitle: dto.chatType == "meeting" ? "Meeting chat" : nil,
                participants: participants,
                lastActivityAt: activityDate,
                unreadCount: unreadCount,
                peerID: kind == .direct ? others.first?.userId.map(UserID.init) : nil,
                preview: visible ? last?.preview(mine: mine, group: kind == .group) : nil,
                callRecipients: others.compactMap(\.email)
            )
        }
    }

    // Native conversations may only identify the peer in the thread ID.
    private func lookupContacts(_ userIDs: [UserID]) async {
        let missing = Set(userIDs.map { $0.rawValue.lowercased() })
            .filter { contacts[$0] == nil && UUID(uuidString: $0) != nil }.sorted()
        for offset in stride(from: 0, to: missing.count, by: 15) {
            let ids = missing.dropFirst(offset).prefix(15).map { "'\($0)'" }.joined(separator: ",")
            do {
                let url = try endpoint(["users"], query: [
                    ("$select", "id,displayName,userPrincipalName,mail"), ("$filter", "id in (\(ids))")
                ])
                for user in try await listAll(VerifiedGraphUser.self, url: url) {
                    contacts[user.id.lowercased()] = user
                }
            } catch { break } // Missing directory access must not block chat.
        }
    }

    private func resolveDirectChats(_ chats: [Conversation]) async -> [Conversation] {
        await lookupContacts(chats.compactMap(\.peerID))
        return chats.map { chat in
            guard let id = chat.peerID, let peer = contacts[id.rawValue.lowercased()] else { return chat }
            var resolved = chat
            resolved.title = peer.displayName
            if let address = peer.userPrincipalName ?? peer.mail { resolved.callRecipients = [address] }
            return resolved
        }
    }

    func setPreferredPresence(_ status: UserPresence?, accountID: AccountID) async throws {
        try verifyAccount(accountID)
        guard configuration.canKeepGreen, status != .unknown else {
            throw ChatServiceError.readOnlyMode("Changing status needs Presence.ReadWrite permission.")
        }
        if configuration.usesNativeTeamsChat {
            try await setTeamsPreferredPresence(status)
            return
        }
        let action = status == nil ? "clearUserPreferredPresence" : "setUserPreferredPresence"
        let url = try endpoint(["users", profile.userID.rawValue, "presence", action])
        var body = [String: String]()
        if let status {
            let availability = switch status {
            case .doNotDisturb: "DoNotDisturb"
            case .beRightBack: "BeRightBack"
            default: status.rawValue
            }
            body = ["availability": availability, "activity": status == .offline ? "OffWork" : availability,
                    "expirationDuration": "PT1H"]
        }
        _ = try await sendRequest("POST", url: url, body: body)
    }

    func setKeepGreen(_ enabled: Bool, accountID: AccountID) async throws {
        try verifyAccount(accountID)
        guard configuration.canKeepGreen else {
            throw ChatServiceError.readOnlyMode("Keep green needs Presence.ReadWrite permission.")
        }
        let url = try endpoint(["users", profile.userID.rawValue, "presence", enabled ? "setPresence" : "clearPresence"])
        var body = ["sessionId": configuration.clientID]
        if enabled {
            body["availability"] = "Available"
            body["activity"] = "Available"
            body["expirationDuration"] = "PT5M"
        }
        _ = try await sendRequest("POST", url: url, body: body, allowNotFound: !enabled)
    }

    func presence(accountID: AccountID, userIDs: [UserID]) async throws -> [UserID: UserPresence] {
        try verifyAccount(accountID)
        if configuration.usesNativeTeamsChat {
            return try await teamsPresence(accountID: accountID, userIDs: userIDs)
        }
        struct Entry: Decodable {
            let id: String
            let availability: String?
        }
        if !configuration.canReadPresence {
            guard configuration.canReadOwnPresence, userIDs.contains(profile.userID) else { return [:] }
            let data = try await sendRequest("GET", url: endpoint(["me", "presence"]))
            let entry = try decode(Entry.self, from: data)
            guard isCurrentUser(entry.id) else { return [:] }
            return [UserID(entry.id.lowercased()): UserPresence(availability: entry.availability)]
        }
        let ids = Set(userIDs.lazy.map { $0.rawValue.lowercased() }.filter { UUID(uuidString: $0) != nil })
        let url = try endpoint(["communications", "getPresencesByUserId"])
        var result = [UserID: UserPresence]()
        let ordered = ids.sorted()
        for start in stride(from: 0, to: ordered.count, by: 650) {
            try Task.checkCancellation()
            let body = ["ids": Array(ordered[start...].prefix(650))]
            let data = try await sendRequest("POST", url: url, body: body)
            for entry in try decode(GraphListResponse<Entry>.self, from: data).value {
                let id = entry.id.lowercased()
                if ids.contains(id) { result[UserID(id)] = UserPresence(availability: entry.availability) }
            }
        }
        return result
    }

    // Teams desktop uses its own presence resource (`PresenceRW`), not Graph Presence.Read.All.
    private func teamsPresence(accountID: AccountID, userIDs: [UserID]) async throws -> [UserID: UserPresence] {
        struct Entry: Decodable {
            struct Presence: Decodable {
                let availability: String?
                let activity: String?
            }
            let mri: String
            let presence: Presence?
        }
        let ids = Set(userIDs.lazy.map { $0.rawValue.lowercased() }.filter { UUID(uuidString: $0) != nil })
            .sorted()
        guard !ids.isEmpty else { return [:] }
        let token = try await tokenProvider.accessToken(for: profile.id, resource: .presence)
        var result = [UserID: UserPresence]()
        for start in stride(from: 0, to: ids.count, by: 650) {
            try Task.checkCancellation()
            let body = try JSONEncoder().encode(ids[start...].prefix(650).map { ["mri": "8:orgid:\($0)"] })
            let request = teamsPresenceRequest(
                "POST", path: "v1/presence/getpresence/", body: body, token: token, correlationID: UUID()
            )
            let (data, response) = try await transport.send(request)
            try validateHTTPResponse(response, body: data)
            for entry in try decode([Entry].self, from: data) {
                let id = entry.mri.hasPrefix("8:orgid:")
                    ? String(entry.mri.dropFirst("8:orgid:".count)).lowercased()
                    : entry.mri.lowercased()
                guard ids.contains(id) else { continue }
                result[UserID(id)] = UserPresence(availability: entry.presence?.availability ?? entry.presence?.activity)
            }
        }
        return result
    }

    private func setTeamsPreferredPresence(_ status: UserPresence?) async throws {
        var body: Data?
        if let status {
            let availability = switch status {
            case .doNotDisturb: "DoNotDisturb"
            case .beRightBack: "BeRightBack"
            default: status.rawValue
            }
            var payload = ["availability": availability]
            if status == .offline { payload["activity"] = "OffWork" }
            body = try JSONEncoder().encode(payload)
        }
        let token = try await tokenProvider.accessToken(for: profile.id, resource: .presence)
        let request = teamsPresenceRequest(
            "PUT", path: "v1/me/forceavailability/", body: body, token: token,
            caller: "setPresence", correlationID: UUID()
        )
        let (data, response) = try await transport.send(request)
        try validateHTTPResponse(response, body: data)
    }

    private func teamsPresenceRequest(
        _ method: String,
        path: String,
        body: Data?,
        token: String,
        caller: String? = nil,
        correlationID: UUID
    ) -> URLRequest {
        let url = URL(string: EntraOAuthConfiguration.microsoftTeamsPresenceBaseURL.absoluteString + path)!
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Teams-V2-Desktop", forHTTPHeaderField: "x-ms-client-user-agent")
        request.setValue(correlationID.uuidString.lowercased(), forHTTPHeaderField: "x-ms-correlation-id")
        if let caller { request.setValue(caller, forHTTPHeaderField: "x-ms-client-caller") }
        if configuration.clientID == EntraOAuthConfiguration.microsoftTeamsClientID {
            request.setValue(EntraOAuthConfiguration.microsoftTeamsUserAgent, forHTTPHeaderField: "User-Agent")
        }
        request.httpBody = body
        return request
    }

    enum PhotoID: Hashable, Sendable {
        case user(UserID)
        case team(String)
    }

    func photo(for id: PhotoID) async throws -> Data {
        let url: URL
        switch id {
        case .user(let userID):
            let user = userID == profile.userID ? ["me"] : ["users", userID.rawValue]
            url = try endpoint(user + ["photos", "64x64", "$value"])
        case .team(let teamID):
            url = try endpoint(["teams", teamID, "photo", "$value"])
        }
        return try await sendRequest("GET", url: url, headers: ["Accept": "image/*"])
    }

    private func members(in chatID: ChatID) async throws -> [GraphChatMemberDTO] {
        let path: [String]
        if let channel = Self.channelAddress(chatID) {
            path = ["teams", channel.team, "channels", channel.channel, "members"]
        } else {
            path = ["chats", chatID.rawValue, "members"]
        }
        return try await listAll(GraphChatMemberDTO.self, url: endpoint(path))
    }

    func callRecipients(for destination: Destination) async throws -> [String] {
        try verifyAccount(destination.accountID)
        if let nativeChat {
            let people = try await nativeChat.mentionCandidates(for: destination)
            await lookupContacts(people.map(\.userID))
            return people.compactMap { person in
                let user = contacts[person.userID.rawValue.lowercased()]
                return user?.userPrincipalName ?? user?.mail
            }
        }
        return try await members(in: destination.chatID).filter { !isCurrentUser($0.userId) }.compactMap(\.email)
    }

    public func mentionCandidates(for destination: Destination) async throws -> [Mention] {
        try verifyAccount(destination.accountID)
        if let nativeChat, !Self.isChannel(destination.chatID) {
            let members = try await nativeChat.mentionCandidates(for: destination)
            await lookupContacts(members.filter { $0.displayName.isEmpty }.map(\.userID))
            return members.compactMap { member in
                if !member.displayName.isEmpty { return member }
                guard let peer = contacts[member.userID.rawValue.lowercased()] else { return nil }
                return Mention(userID: member.userID, displayName: peer.displayName)
            }
        }
        try requireMessagingPermission(for: destination.chatID)
        return try await members(in: destination.chatID).compactMap { member in
            guard let id = member.userId, let name = member.displayName, !isCurrentUser(id) else { return nil }
            return Mention(userID: UserID(id), displayName: name)
        }
    }

    public func listChannels(
        accountID: AccountID,
        sessionGeneration: SessionGeneration
    ) async throws -> [Conversation] {
        try verifyAccount(accountID)
        guard configuration.includeChannels else { return [] }
        let teams = try await listAll(GraphTeamDTO.self, url: endpoint(["me", "joinedTeams"]))
        var result: [Conversation] = []
        var seen = Set<ChatID>()
        var teamError: ChatServiceError?
        for team in teams {
            let url = try endpoint(
                ["teams", team.id, "channels"],
                query: [("$select", "id,displayName,createdDateTime")]
            )
            let channels: [GraphChannelDTO]
            do {
                channels = try await listAll(GraphChannelDTO.self, url: url)
            } catch let error as ChatServiceError {
                guard case .unavailable = error else { throw error }
                teamError = teamError ?? error
                continue
            }
            for channel in channels {
                let chatID = ChatID("graph-channel/\(team.id)/\(channel.id)")
                guard seen.insert(chatID).inserted else { continue }
                result.append(Conversation(
                    key: ConversationKey(accountID: accountID, chatID: chatID),
                    kind: .channel,
                    title: trimmed(channel.displayName) ?? channel.id,
                    subtitle: trimmed(team.displayName) ?? team.id,
                    teamID: team.id,
                    lastActivityAt: Self.parseISO8601(channel.createdDateTime) ?? .distantPast
                ))
            }
        }
        if result.isEmpty, let teamError { throw teamError }
        return result
    }

    // Persist both IDs in the conversation key so cached destinations work before rediscovery.
    nonisolated static func isChannel(_ chatID: ChatID) -> Bool {
        chatID.rawValue.hasPrefix("graph-channel/")
    }

    nonisolated static func channelID(_ chatID: ChatID) -> String? {
        channelAddress(chatID)?.channel
    }

    private nonisolated static func channelAddress(_ chatID: ChatID) -> (team: String, channel: String)? {
        guard isChannel(chatID) else { return nil }
        let parts = chatID.rawValue.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3, !parts[1].isEmpty, !parts[2].isEmpty else { return nil }
        return (String(parts[1]), String(parts[2]))
    }

    private func messagesPath(_ chatID: ChatID, replyingTo root: MessageID? = nil) throws -> [String] {
        guard Self.isChannel(chatID) else {
            guard root == nil else {
                throw ChatServiceError.sendFailed("Microsoft Graph supports threaded replies in channels only.")
            }
            return ["chats", chatID.rawValue, "messages"]
        }
        guard configuration.includeChannels, let address = Self.channelAddress(chatID) else {
            throw ChatServiceError.conversationNotFound(chatID)
        }
        var path = ["teams", address.team, "channels", address.channel, "messages"]
        if let root { path += [root.rawValue, "replies"] }
        return path
    }

    public func fetchMessages(
        for destination: Destination,
        limit: Int,
        before messageID: MessageID?
    ) async throws -> MessagePage {
        try verifyAccount(destination.accountID)
        let isChannel = Self.isChannel(destination.chatID)
        if let nativeChat, !isChannel {
            return try await nativeChat.fetchMessages(for: destination, limit: limit, before: messageID)
        }

        let requestURL: URL
        if messageID != nil {
            guard let nextLink = history[destination.chatID]?.next else {
                return MessagePage(conversationKey: destination.conversationKey, messages: [], hasMore: false)
            }
            requestURL = nextLink
        } else {
            var query = [("$top", String(max(1, min(limit, 50))))]
            if isChannel { query.append(("$expand", "replies")) }
            let path = try messagesPath(destination.chatID)
            requestURL = try endpoint(isChannel ? path : ["me"] + path, query: query)
        }

        let data = try await sendRequest("GET", url: requestURL)
        let response = try decode(GraphListResponse<GraphChatMessageDTO>.self, from: data)

        var parsed: [ChatMessage] = []
        for dto in response.value {
            if let message = mapMessage(dto, in: destination.chatID) { parsed.append(message) }
            guard isChannel else { continue }
            var replies = dto.replies ?? []
            if let link = dto.repliesNextLink,
               let next = trustedNextLink(link, for: requestURL.appending(component: dto.id).appending(component: "replies")) {
                replies += try await listAll(GraphChatMessageDTO.self, url: next)
            }
            parsed += replies.compactMap { mapMessage($0, in: destination.chatID, parent: MessageID(dto.id)) }
        }
        parsed.sort { $0.timestamp < $1.timestamp }

        if messageID != nil || history[destination.chatID] == nil {
            history[destination.chatID] = MessageHistoryCursor(next: trustedNextLink(response.nextLink, for: requestURL))
        }

        return MessagePage(
            conversationKey: destination.conversationKey,
            messages: parsed,
            hasMore: history[destination.chatID]?.next != nil
        )
    }

    private func isCurrentUser(_ userID: String?) -> Bool {
        userID?.caseInsensitiveCompare(profile.userID.rawValue) == .orderedSame
    }

    private func mapMessage(_ dto: GraphChatMessageDTO, in chatID: ChatID, parent: MessageID? = nil) -> ChatMessage? {
        guard dto.messageType?.lowercased() != "systemeventmessage" else { return nil }
        let raw = dto.body?.content ?? ""
        let text = dto.body?.contentType?.lowercased() == "html"
            ? Self.stripHTML(raw, chat: true)
            : raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let plain = SharedFile.append(dto.attachments, to: text)
        guard !plain.isEmpty else { return nil }
        var message = ChatMessage(
            key: MessageKey(accountID: profile.id, chatID: chatID, messageID: MessageID(dto.id)),
            senderName: trimmed(dto.from?.user?.displayName) ?? "Unknown",
            isFromCurrentUser: isCurrentUser(dto.from?.user?.id),
            body: plain,
            timestamp: Self.parseISO8601(dto.createdDateTime) ?? Date(),
            parentMessageID: parent ?? dto.replyToId.map(MessageID.init),
            senderID: dto.from?.user?.id.map(UserID.init),
            mentions: dto.mentions?.compactMap { item in
                guard let id = item.mentioned?.user?.id, let name = item.mentionText else { return nil }
                return Mention(userID: isCurrentUser(id) ? profile.userID : UserID(id), displayName: name)
            }
        )
        for reaction in dto.reactions ?? [] {
            guard let emoji = reaction.emoji, let id = trimmed(reaction.user?.user?.id) else { continue }
            let mine = isCurrentUser(id)
            let name = trimmed(reaction.user?.user?.displayName) ?? (mine ? profile.userDisplayName : "Unknown")
            let reactor = ReactionReactor(userID: mine ? profile.userID : UserID(id), displayName: name)
            message.setReaction(emoji, from: reactor, isAdded: true)
        }
        return message
    }

    func markChatRead(_ destination: Destination) async throws {
        try verifyAccount(destination.accountID)
        guard configuration.canMarkChatRead, !Self.isChannel(destination.chatID) else {
            throw ChatServiceError.readOnlyMode("Syncing chat read state requires Chat.ReadWrite.")
        }
        let url = try endpoint(["chats", destination.chatID.rawValue, "markChatReadForUser"])
        let user = ["id": profile.userID.rawValue, "tenantId": profile.tenantID.rawValue]
        _ = try await sendRequest("POST", url: url, body: ["user": user])
    }

    private func requireMessagingPermission(for chatID: ChatID) throws {
        if Self.isChannel(chatID) {
            guard configuration.canSendChannelMessages else {
                throw ChatServiceError.readOnlyMode("Sending and reacting in channels requires ChannelMessage.Send.")
            }
        } else if isReadOnly {
            throw ChatServiceError.readOnlyMode("Sending and reactions are disabled for this account.")
        }
    }

    public func sendReply(_ command: SendReplyCommand) async throws -> ChatMessage {
        let destination = command.destination
        try verifyAccount(destination.accountID)
        if let nativeChat, !Self.isChannel(destination.chatID) {
            return try await nativeChat.sendReply(command)
        }
        try requireMessagingPermission(for: destination.chatID)
        guard trimmed(command.body) != nil else { throw ChatServiceError.sendFailed("Enter a message.") }

        let url = try endpoint(messagesPath(destination.chatID, replyingTo: destination.threadRootMessageID))
        let mentions = command.mentions.enumerated().map { index, person in
            let user = GraphUserDTO(id: person.userID.rawValue, displayName: person.displayName)
            return GraphMentionDTO(id: index, mentionText: person.displayName, mentioned: GraphFromDTO(user: user))
        }
        let body = mentions.isEmpty
            ? GraphMessageBodyDTO(contentType: "text", content: command.body)
            : GraphMessageBodyDTO(contentType: "html", content: command.mentions.htmlBody(command.body))
        let payload = GraphSendMessageRequest(body: body, mentions: mentions.isEmpty ? nil : mentions)
        let data = try await sendRequest("POST", url: url, body: payload)
        let dto = try decode(GraphChatMessageDTO.self, from: data)

        return ChatMessage(
            key: MessageKey(accountID: profile.id, chatID: command.destination.chatID, messageID: MessageID(dto.id)),
            senderName: dto.from?.user?.displayName ?? profile.userDisplayName,
            isFromCurrentUser: true,
            body: command.body,
            timestamp: Self.parseISO8601(dto.createdDateTime) ?? Date(),
            parentMessageID: command.destination.threadRootMessageID,
            senderID: profile.userID, mentions: command.mentions
        )
    }

    public func toggleReaction(_ command: ToggleReactionCommand) async throws -> ChatMessage {
        let destination = command.destination
        try verifyAccount(destination.accountID)
        if let nativeChat, !Self.isChannel(destination.chatID) {
            return try await nativeChat.toggleReaction(command)
        }
        try requireMessagingPermission(for: destination.chatID)
        let key = try command.validatedKey(for: profile)
        let root = command.snapshot?.parentMessageID ?? destination.threadRootMessageID
        let path = try messagesPath(destination.chatID, replyingTo: root) + [command.messageID.rawValue]
        var message: ChatMessage
        if let snapshot = command.snapshot {
            message = snapshot
        } else {
            let data = try await sendRequest("GET", url: endpoint(path))
            let dto = try decode(GraphChatMessageDTO.self, from: data)
            guard let current = mapMessage(dto, in: destination.chatID, parent: root), current.key == key else {
                throw ChatServiceError.messageNotFound(command.messageID)
            }
            message = current
        }
        let add = !message.hasReaction(command.emoji, from: profile.userID)
        let url = try endpoint(path + [add ? "setReaction" : "unsetReaction"])
        _ = try await sendRequest("POST", url: url, body: ["reactionType": command.emoji])
        message.setReaction(command.emoji, from: command.reactor, isAdded: add)
        return message
    }

    // MARK: - Calendar

    public func listCalendarEvents(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        from: Date,
        to: Date
    ) async throws -> [CalendarEvent] {
        try verifyAccount(accountID)
        guard supportsCalendar else { throw ChatServiceError.unavailable("Calendar access is disabled.") }
        let url = try endpoint(["me", "calendarView"], query: [
            ("startDateTime", Self.formatISO8601(from)),
            ("endDateTime", Self.formatISO8601(to)),
            ("$top", "100"),
            ("$select", "id,subject,start,end,isAllDay,location,organizer,attendees,bodyPreview,onlineMeeting,onlineMeetingUrl,responseStatus,isCancelled"),
            ("$orderby", "start/dateTime"),
        ])
        let events = try await listAll(GraphEventDTO.self, url: url, headers: ["Prefer": "outlook.timezone=\"UTC\""])
        return events.map(mapEvent)
    }

    public func respondToCalendarEvent(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        eventID: CalendarEventID,
        response: CalendarResponseStatus
    ) async throws {
        guard configuration.canEditCalendar else { throw ChatServiceError.readOnlyMode("Calendar responses require Calendars.ReadWrite.") }
        try verifyAccount(accountID)
        let action: String
        switch response {
        case .accepted: action = "accept"
        case .tentative: action = "tentativelyAccept"
        case .declined: action = "decline"
        case .none, .organizer:
            throw ChatServiceError.sendFailed("Unsupported calendar RSVP status.")
        }
        let url = try endpoint(["me", "events", eventID.rawValue, action])
        _ = try await sendRequest("POST", url: url, body: ["sendResponse": true])
    }

    public func createCalendarEvent(_ request: CreateCalendarEventRequest) async throws -> CalendarEvent {
        guard configuration.canEditCalendar else { throw ChatServiceError.readOnlyMode("Creating calendar events requires Calendars.ReadWrite.") }
        try verifyAccount(request.accountID)
        let url = try endpoint(["me", "events"])
        let payload = GraphCreateEventRequest(
            subject: request.subject,
            start: Self.eventDateTime(request.start, allDay: request.isAllDay),
            end: Self.eventDateTime(request.end, allDay: request.isAllDay),
            isAllDay: request.isAllDay,
            location: request.location.map { GraphLocationDTO(displayName: $0) },
            body: GraphMessageBodyDTO(contentType: "text", content: request.notes),
            attendees: request.attendeeEmails.map {
                GraphAttendeeInputDTO(emailAddress: GraphEmailAddressDTO(name: $0, address: $0), type: "required")
            },
            isOnlineMeeting: request.isOnlineMeeting,
            onlineMeetingProvider: request.isOnlineMeeting ? "teamsForBusiness" : nil
        )
        let data = try await sendRequest("POST", url: url, body: payload)
        return mapEvent(try decode(GraphEventDTO.self, from: data))
    }

    public func deleteCalendarEvent(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        eventID: CalendarEventID
    ) async throws {
        guard configuration.canEditCalendar else { throw ChatServiceError.readOnlyMode("Deleting calendar events requires Calendars.ReadWrite.") }
        try verifyAccount(accountID)
        let url = try endpoint(["me", "events", eventID.rawValue])
        _ = try await sendRequest("DELETE", url: url)
    }

    // MARK: - Mail

    public func listMailFolders(
        accountID: AccountID,
        sessionGeneration: SessionGeneration
    ) async throws -> [MailFolder] {
        try verifyAccount(accountID)
        guard supportsMail else { throw ChatServiceError.unavailable("Mail access is disabled.") }
        let url = try endpoint(["me", "mailFolders"], query: [
            ("$top", "100"), ("$select", "id,displayName,unreadItemCount,totalItemCount")
        ])
        let folders = try await listAll(GraphMailFolderDTO.self, url: url)
        var inboxID: String?
        if !folders.isEmpty, !folders.contains(where: { MailFolderKind.infer(from: $0.displayName ?? "") == .inbox }) {
            let alias = try endpoint(["me", "mailFolders", "inbox"], query: [("$select", "id")])
            let data = try await sendRequest("GET", url: alias)
            inboxID = try decode(GraphMailFolderDTO.self, from: data).id
        }
        return folders.map { dto in
            let name = dto.displayName ?? "Folder"
            return MailFolder(
                id: MailFolderID(dto.id),
                accountID: profile.id,
                kind: dto.id == inboxID ? .inbox : MailFolderKind.infer(from: name),
                displayName: name,
                unreadCount: dto.unreadItemCount ?? 0,
                totalCount: dto.totalItemCount ?? 0
            )
        }
    }

    public func listMailMessages(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        folderID: MailFolderID,
        nextPage: URL?
    ) async throws -> MailPage {
        try verifyAccount(accountID)
        guard supportsMail else { throw ChatServiceError.unavailable("Mail access is disabled.") }
        let first = try endpoint(["me", "mailFolders", folderID.rawValue, "messages"], query: [
            ("$top", "50"),
            ("$orderby", "receivedDateTime desc"),
            ("$select", "id,conversationId,subject,from,replyTo,toRecipients,ccRecipients,receivedDateTime,bodyPreview,body,isRead,flag,hasAttachments,importance,parentFolderId"),
        ])
        if let nextPage, trustedNextLink(nextPage.absoluteString, for: first) == nil {
            throw ChatServiceError.unavailable("Invalid mailbox page.")
        }
        let url = nextPage ?? first
        let data = try await sendRequest("GET", url: url, headers: ["Prefer": "outlook.body-content-type=\"text\""])
        let response = try decode(GraphListResponse<GraphMailMessageDTO>.self, from: data)
        return MailPage(
            messages: response.value.map { mapMail($0, fallbackFolderID: folderID) },
            nextPage: trustedNextLink(response.nextLink, for: url)
        )
    }

    public func setMailRead(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        messageID: MailMessageID,
        isRead: Bool
    ) async throws -> MailMessage {
        guard configuration.canEditMail else { throw ChatServiceError.readOnlyMode("Updating mail requires Mail.ReadWrite.") }
        try verifyAccount(accountID)
        let url = try endpoint(["me", "messages", messageID.rawValue])
        let data = try await sendRequest("PATCH", url: url, body: ["isRead": isRead])
        return mapMail(try decode(GraphMailMessageDTO.self, from: data), fallbackFolderID: .inbox)
    }

    public func setMailFlagged(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        messageID: MailMessageID,
        isFlagged: Bool
    ) async throws -> MailMessage {
        guard configuration.canEditMail else { throw ChatServiceError.readOnlyMode("Updating mail requires Mail.ReadWrite.") }
        try verifyAccount(accountID)
        let url = try endpoint(["me", "messages", messageID.rawValue])
        let body = ["flag": ["flagStatus": isFlagged ? "flagged" : "notFlagged"]]
        let data = try await sendRequest("PATCH", url: url, body: body)
        return mapMail(try decode(GraphMailMessageDTO.self, from: data), fallbackFolderID: .inbox)
    }

    public func moveMailMessage(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        messageID: MailMessageID,
        toFolderID: MailFolderID
    ) async throws -> MailMessage {
        guard configuration.canEditMail else { throw ChatServiceError.readOnlyMode("Moving mail requires Mail.ReadWrite.") }
        try verifyAccount(accountID)
        let url = try endpoint(["me", "messages", messageID.rawValue, "move"])
        let data = try await sendRequest("POST", url: url, body: ["destinationId": toFolderID.rawValue])
        return mapMail(try decode(GraphMailMessageDTO.self, from: data), fallbackFolderID: toFolderID)
    }

    public func deleteMailMessage(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        messageID: MailMessageID
    ) async throws {
        guard configuration.canEditMail else { throw ChatServiceError.readOnlyMode("Deleting mail requires Mail.ReadWrite.") }
        try verifyAccount(accountID)
        let url = try endpoint(["me", "messages", messageID.rawValue])
        _ = try await sendRequest("DELETE", url: url)
    }

    public func sendMail(_ command: SendMailCommand) async throws -> MailMessage {
        guard configuration.canSendMail else { throw ChatServiceError.readOnlyMode("Sending mail requires Mail.Send.") }
        try verifyAccount(command.accountID)

        let message = GraphOutgoingMailDTO(
            subject: command.subject,
            body: GraphMessageBodyDTO(contentType: "text", content: command.body),
            toRecipients: command.to.map { GraphRecipientDTO(emailAddress: GraphEmailAddressDTO(name: nil, address: $0)) },
            ccRecipients: command.cc.map { GraphRecipientDTO(emailAddress: GraphEmailAddressDTO(name: nil, address: $0)) }
        )
        if let replyID = command.replyToMessageID {
            let url = try endpoint(["me", "messages", replyID.rawValue, "reply"])
            _ = try await sendRequest("POST", url: url, body: ["message": message])
        } else {
            let url = try endpoint(["me", "sendMail"])
            let payload = GraphSendMailRequest(message: message, saveToSentItems: true)
            _ = try await sendRequest("POST", url: url, body: payload)
        }

        return MailMessage(
            key: MailMessageKey(accountID: profile.id, messageID: MailMessageID("sent-\(UUID().uuidString)")),
            folderID: .sent,
            subject: command.subject,
            from: MailAddress(name: profile.userDisplayName, address: profile.userEmail ?? ""),
            to: command.to.map { MailAddress(name: $0, address: $0) },
            cc: command.cc.map { MailAddress(name: $0, address: $0) },
            receivedAt: Date(),
            bodyPreview: String(command.body.prefix(120)),
            bodyText: command.body,
            isRead: true
        )
    }

    private func verifyAccount(_ accountID: AccountID) throws {
        try Task.checkCancellation()
        guard accountID == profile.id else {
            throw ChatServiceError.unavailable("Account mismatch for Graph service.")
        }
    }

    private func endpoint(_ path: [String], query: [(String, String)] = []) throws -> URL {
        guard path.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw ChatServiceError.unavailable("Invalid Graph endpoint.")
        }
        let base = path.reduce(configuration.baseURL) { $0.appending(component: $1) }
        guard !query.isEmpty else { return base }
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        components?.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let url = components?.url else {
            throw ChatServiceError.unavailable("Invalid Graph endpoint.")
        }
        return url
    }

    private func sendRequest(
        _ method: String,
        url: URL,
        body: (any Encodable)? = nil,
        headers: [String: String] = [:],
        allowNotFound: Bool = false
    ) async throws -> Data {
        let token = try await tokenProvider.accessToken(for: profile.id)
        try Task.checkCancellation()
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(headers["Accept"] ?? "application/json", forHTTPHeaderField: "Accept")
        if configuration.clientID == EntraOAuthConfiguration.microsoftTeamsClientID {
            request.setValue(EntraOAuthConfiguration.microsoftTeamsUserAgent, forHTTPHeaderField: "User-Agent")
            request.setValue(UUID().uuidString.lowercased(), forHTTPHeaderField: "client-request-id")
        }
        for (key, value) in headers where key != "Accept" {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }

        let (data, httpResponse) = try await transport.send(request)
        if allowNotFound && httpResponse.statusCode == 404 { return data }
        try validateHTTPResponse(httpResponse, body: data)
        return data
    }

    private func validateHTTPResponse(_ response: HTTPURLResponse, body: Data = Data()) throws {
        switch response.statusCode {
        case 200..<300:
            return
        case 401, 403:
            throw ChatServiceError.unavailable(
                "Authorization required or tenant consent revoked (HTTP \(response.statusCode))\(Self.graphErrorDetail(from: body))."
            )
        case 429, 503:
            let retrySeconds = response.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
            throw ChatServiceError.rateLimited(retryAfterSeconds: retrySeconds)
        default:
            throw ChatServiceError.unavailable("Graph request failed (HTTP \(response.statusCode)).")
        }
    }

    private static func graphErrorDetail(from data: Data) -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let error = root["error"] as? [String: Any]
        else { return "" }
        let code = error["code"] as? String ?? "GraphError"
        let message = (error["message"] as? String ?? "")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        return message.isEmpty ? ": \(code)" : ": \(code) — \(message.prefix(500))"
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw ChatServiceError.unavailable("Failed to parse Graph response: \(error.localizedDescription)")
        }
    }

    private func trimmed(_ value: String?) -> String? {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private static func eventDateTime(_ date: Date, allDay: Bool) -> GraphDateTimeDTO {
        // A dateTimeTimeZone carries the zone separately. All-day events use calendar dates at midnight.
        if allDay {
            let day = date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
            return GraphDateTimeDTO(dateTime: "\(day)T00:00:00", timeZone: "UTC")
        }
        return GraphDateTimeDTO(dateTime: String(formatISO8601(date).dropLast()), timeZone: "UTC")
    }

    private func mapEvent(_ dto: GraphEventDTO) -> CalendarEvent {
        let now = Date()
        let start = Self.parseGraphDateTime(dto.start?.dateTime, allDay: dto.isAllDay == true) ?? now
        let end = Self.parseGraphDateTime(dto.end?.dateTime, allDay: dto.isAllDay == true) ?? start.addingTimeInterval(1800)
        let joinURLString = dto.onlineMeeting?.joinUrl ?? dto.onlineMeetingUrl
        let joinURL = joinURLString.flatMap(URL.init(string:))
        let attendees = (dto.attendees ?? []).map { a in
            CalendarAttendee(
                name: a.emailAddress?.name ?? a.emailAddress?.address ?? "Attendee",
                email: a.emailAddress?.address ?? "",
                status: Self.mapResponseStatus(a.status?.response)
            )
        }
        return CalendarEvent(
            key: CalendarEventKey(accountID: profile.id, eventID: CalendarEventID(dto.id)),
            subject: trimmed(dto.subject) ?? "(No title)",
            start: start,
            end: end,
            isAllDay: dto.isAllDay ?? false,
            location: trimmed(dto.location?.displayName),
            organizerName: dto.organizer?.emailAddress?.name ?? dto.organizer?.emailAddress?.address ?? "Organizer",
            organizerEmail: dto.organizer?.emailAddress?.address,
            attendees: attendees,
            bodyPreview: dto.bodyPreview ?? "",
            onlineMeetingURL: joinURL,
            responseStatus: Self.mapResponseStatus(dto.responseStatus?.response),
            isCancelled: dto.isCancelled ?? false
        )
    }

    private func mapMail(_ dto: GraphMailMessageDTO, fallbackFolderID: MailFolderID) -> MailMessage {
        let rawBody = dto.body?.content ?? dto.bodyPreview ?? ""
        let bodyText = dto.body?.contentType?.lowercased() == "html"
            ? Self.stripHTML(rawBody)
            : rawBody.trimmingCharacters(in: .whitespacesAndNewlines)
        let fromAddr = MailAddress(
            name: dto.from?.emailAddress?.name ?? dto.from?.emailAddress?.address ?? "Unknown",
            address: dto.from?.emailAddress?.address ?? ""
        )
        func address(_ r: GraphRecipientDTO) -> MailAddress? {
            guard let addr = r.emailAddress?.address else { return nil }
            return MailAddress(name: r.emailAddress?.name ?? addr, address: addr)
        }
        let importance: MailImportance
        switch dto.importance?.lowercased() {
        case "high": importance = .high
        case "low": importance = .low
        default: importance = .normal
        }
        return MailMessage(
            key: MailMessageKey(accountID: profile.id, messageID: MailMessageID(dto.id)),
            folderID: dto.parentFolderId.map(MailFolderID.init) ?? fallbackFolderID,
            conversationID: dto.conversationId,
            subject: trimmed(dto.subject) ?? "(No subject)",
            from: fromAddr,
            replyTo: dto.replyTo?.compactMap(address),
            to: (dto.toRecipients ?? []).compactMap(address),
            cc: (dto.ccRecipients ?? []).compactMap(address),
            receivedAt: Self.parseISO8601(dto.receivedDateTime) ?? Date(),
            bodyPreview: dto.bodyPreview ?? String(bodyText.prefix(120)),
            bodyText: bodyText,
            isRead: dto.isRead ?? false,
            isFlagged: dto.flag?.flagStatus?.lowercased() == "flagged",
            hasAttachments: dto.hasAttachments ?? false,
            importance: importance
        )
    }

    private static func mapResponseStatus(_ raw: String?) -> CalendarResponseStatus {
        switch raw?.lowercased() {
        case "organizer": return .organizer
        case "accepted": return .accepted
        case "tentativelyaccepted": return .tentative
        case "declined": return .declined
        default: return .none
        }
    }

    private static let isoFractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let isoStandard = Date.ISO8601FormatStyle(includingFractionalSeconds: false)

    private static func formatISO8601(_ date: Date) -> String {
        date.formatted(isoStandard)
    }

    private static func parseISO8601(_ value: String?) -> Date? {
        guard let value else { return nil }
        return (try? Date(value, strategy: isoFractional)) ?? (try? Date(value, strategy: isoStandard))
    }

    private static func parseGraphDateTime(_ value: String?, allDay: Bool) -> Date? {
        guard let value else { return nil }
        if allDay, value.dropFirst(10).hasPrefix("T00:00:00") {
            let style = Date.ISO8601FormatStyle(timeZone: .current).year().month().day()
            return try? Date(String(value.prefix(10)), strategy: style)
        }
        if let parsed = parseISO8601(value) { return parsed }
        // Graph calendarView with Prefer: outlook.timezone="UTC" may omit trailing Z.
        return parseISO8601(value.hasSuffix("Z") ? value : "\(value)Z")
    }

    private func listAll<T: Decodable>(
        _ type: T.Type,
        url: URL,
        headers: [String: String] = [:]
    ) async throws -> [T] {
        var next: URL? = url
        var visited = Set<URL>()
        var values: [T] = []
        while let page = next, visited.insert(page).inserted {
            try Task.checkCancellation()
            let data = try await sendRequest("GET", url: page, headers: headers)
            let response = try decode(GraphListResponse<T>.self, from: data)
            values += response.value
            next = trustedNextLink(response.nextLink, for: url)
        }
        return values
    }

    private func trustedNextLink(_ value: String?, for collection: URL) -> URL? {
        guard let value, let url = URL(string: value), url != collection, isTrustedGraphURL(url),
              collectionPath(url) == collectionPath(collection) else { return nil }
        return url
    }

    // Graph can canonicalize /me/chats as /chats or /users/{my-id}/chats in continuation links.
    // Keep opaque chat, team, channel and message identifiers case-sensitive.
    private func collectionPath(_ url: URL) -> [String] {
        var path = url.pathComponents
        let start = configuration.baseURL.pathComponents.count
        if path.count > start + 2, path[start] == "users", isCurrentUser(path[start + 1]) {
            path.replaceSubrange(start...(start + 1), with: ["me"])
        }
        if path.count > start + 1, path[start] == "me", path[start + 1] == "chats" {
            path.remove(at: start)
        }
        if let last = path.last { path[path.count - 1] = last.lowercased() }
        return path
    }

    private func isTrustedGraphURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" &&
        url.user == nil && url.password == nil && url.port == configuration.baseURL.port &&
        url.host?.lowercased() == configuration.baseURL.host?.lowercased()
    }

    public static func stripHTML(_ html: String, chat: Bool = false) -> String {
        var normalized = html
        if chat, html.contains("<") {
            normalized = normalized.replacing(/(?i)<at\b[^>]*>/, with: "@")
            // Keep alt text and short link destinations. Never fetch embedded resources.
            normalized = normalized.replacing(/(?i)<img\b[^>]*>/) { tag in
                guard let alt = tag.output.firstMatch(of: /(?i)\balt=["']([^"'<>]+)["']/)?.1,
                      alt.count <= 80 else { return "[Image]" }
                if alt.count == 1 || tag.output.localizedCaseInsensitiveContains("emoji") { return String(alt) }
                return "[Image] \(alt)"
            }
            normalized = normalized.replacing(/(?i)<a\s[^>]*?\bhref=["'](https?:\/\/[^"'<>\s]+)["'][^>]*>([^<]*)<\/a>/) { match in
                let (_, link, label) = match.output
                guard label != link, let url = URL(string: String(link)), url.host != nil,
                      url.user == nil, url.password == nil,
                      link.count <= 100 || MeetingHandoff.isPermittedMeetingURL(url) else { return String(label) }
                return "\(label) \(link)"
            }
        }
        for tag in ["<br>", "<br/>", "<br />", "</p>", "</div>", "</li>"] {
            normalized = normalized.replacingOccurrences(of: tag, with: "\n", options: .caseInsensitive)
        }
        var result = ""
        result.reserveCapacity(normalized.count)
        var insideTag = false
        for char in normalized {
            if char == "<" { insideTag = true }
            else if char == ">" { insideTag = false }
            else if !insideTag { result.append(char) }
        }
        let entities = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"),
        ]
        for (entity, replacement) in entities {
            result = result.replacingOccurrences(of: entity, with: replacement)
        }
        result = result.replacingOccurrences(of: "\r\n", with: "\n")
        while result.contains("\n\n\n") {
            result = result.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct GraphListResponse<T: Decodable>: Decodable {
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
    let members: [GraphChatMemberDTO]?
    let viewpoint: GraphChatViewpointDTO?
    let lastMessagePreview: GraphChatPreviewDTO?
}

private struct GraphChatPreviewDTO: Decodable {
    let createdDateTime: String?
    let messageType: String?
    let isDeleted: Bool?
    let from: GraphFromDTO?
    let body: GraphMessageBodyDTO?

    func preview(mine: Bool, group: Bool) -> String? {
        guard let content = body?.content else { return nil }
        let text = body?.contentType?.lowercased() == "html" ? GraphChatService.stripHTML(content, chat: true) : content
        guard !text.isEmpty else { return nil }
        let author = mine ? "You" : (group ? from?.user?.displayName : nil)
        return (author.map { "\($0): " } ?? "") + text.prefix(160).replacingOccurrences(of: "\n", with: " ")
    }
}

private struct GraphChatMemberDTO: Decodable {
    let displayName: String?
    let userId: String?
    let email: String?
}

private struct GraphChatViewpointDTO: Decodable {
    let lastMessageReadDateTime: String?
}

private struct GraphTeamDTO: Decodable {
    let id: String
    let displayName: String?
}

private struct GraphChannelDTO: Decodable {
    let id: String
    let displayName: String?
    let createdDateTime: String?
}

private struct GraphChatMessageDTO: Decodable {
    let id: String
    let messageType: String?
    let replyToId: String?
    let createdDateTime: String?
    let from: GraphFromDTO?
    let body: GraphMessageBodyDTO?
    let attachments: [SharedFile]?
    let reactions: [GraphReactionDTO]?
    let mentions: [GraphMentionDTO]?
    let replies: [GraphChatMessageDTO]?
    let repliesNextLink: String?

    enum CodingKeys: String, CodingKey {
        case id, messageType, replyToId, createdDateTime, from, body, attachments, reactions, mentions, replies
        case repliesNextLink = "replies@odata.nextLink"
    }
}

private struct GraphReactionDTO: Decodable {
    let reactionType: String?
    let user: GraphFromDTO?

    var emoji: String? {
        guard let reactionType else { return nil }
        // Older messages use named reactions. Graph's write APIs accept Unicode.
        switch reactionType {
        case "like": return "👍"
        case "angry": return "😠"
        case "sad": return "😢"
        case "laugh": return "😂"
        case "heart", "❤": return "❤️"
        case "surprised": return "😮"
        default: return reactionType.count == 1 ? reactionType : nil
        }
    }
}

private struct GraphFromDTO: Codable { let user: GraphUserDTO? }
private struct GraphUserDTO: Codable { let id: String?; let displayName: String? }
private struct GraphMessageBodyDTO: Codable { let contentType: String?; let content: String? }
private struct GraphMentionDTO: Codable {
    let id: Int?
    let mentionText: String?
    let mentioned: GraphFromDTO?
}

private struct GraphSendMessageRequest: Encodable {
    let body: GraphMessageBodyDTO
    let mentions: [GraphMentionDTO]?
}

private struct GraphDateTimeDTO: Codable { let dateTime: String?; let timeZone: String? }
private struct GraphLocationDTO: Codable { let displayName: String? }
private struct GraphEmailAddressDTO: Codable { let name: String?; let address: String? }
private struct GraphRecipientDTO: Codable { let emailAddress: GraphEmailAddressDTO? }
private struct GraphResponseStatusDTO: Decodable { let response: String? }
private struct GraphOnlineMeetingDTO: Decodable { let joinUrl: String? }
private struct GraphAttendeeDTO: Decodable { let emailAddress: GraphEmailAddressDTO?; let status: GraphResponseStatusDTO? }
private struct GraphAttendeeInputDTO: Encodable { let emailAddress: GraphEmailAddressDTO; let type: String }

private struct GraphEventDTO: Decodable {
    let id: String
    let subject: String?
    let start: GraphDateTimeDTO?
    let end: GraphDateTimeDTO?
    let isAllDay: Bool?
    let location: GraphLocationDTO?
    let organizer: GraphRecipientDTO?
    let attendees: [GraphAttendeeDTO]?
    let bodyPreview: String?
    let onlineMeeting: GraphOnlineMeetingDTO?
    let onlineMeetingUrl: String?
    let responseStatus: GraphResponseStatusDTO?
    let isCancelled: Bool?
}

private struct GraphCreateEventRequest: Encodable {
    let subject: String
    let start: GraphDateTimeDTO
    let end: GraphDateTimeDTO
    let isAllDay: Bool
    let location: GraphLocationDTO?
    let body: GraphMessageBodyDTO
    let attendees: [GraphAttendeeInputDTO]
    let isOnlineMeeting: Bool
    let onlineMeetingProvider: String?
}

private struct GraphMailFolderDTO: Decodable {
    let id: String
    let displayName: String?
    let unreadItemCount: Int?
    let totalItemCount: Int?
}

private struct GraphMailFlagDTO: Codable { let flagStatus: String? }

private struct GraphMailMessageDTO: Decodable {
    let id: String
    let conversationId: String?
    let parentFolderId: String?
    let subject: String?
    let from: GraphRecipientDTO?
    let replyTo: [GraphRecipientDTO]?
    let toRecipients: [GraphRecipientDTO]?
    let ccRecipients: [GraphRecipientDTO]?
    let receivedDateTime: String?
    let bodyPreview: String?
    let body: GraphMessageBodyDTO?
    let isRead: Bool?
    let flag: GraphMailFlagDTO?
    let hasAttachments: Bool?
    let importance: String?
}

private struct GraphOutgoingMailDTO: Encodable {
    let subject: String
    let body: GraphMessageBodyDTO
    let toRecipients: [GraphRecipientDTO]
    let ccRecipients: [GraphRecipientDTO]
}

private struct GraphSendMailRequest: Encodable {
    let message: GraphOutgoingMailDTO
    let saveToSentItems: Bool
}
