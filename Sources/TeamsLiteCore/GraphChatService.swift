import Foundation

public struct GraphClientConfiguration: Equatable, Sendable, Codable {
    public let clientID: String
    public let tenantID: String
    public let scopes: [String]
    public let allowSend: Bool
    public let includeCalendar: Bool
    public let includeMail: Bool
    public let usesNativeTeamsChat: Bool
    public let baseURL: URL

    public init(
        clientID: String,
        tenantID: String,
        scopes: [String] = ["Chat.Read"],
        allowSend: Bool = false,
        includeCalendar: Bool? = nil,
        includeMail: Bool? = nil,
        usesNativeTeamsChat: Bool? = nil,
        baseURL: URL = URL(string: "https://graph.microsoft.com/v1.0")!
    ) {
        self.clientID = clientID
        self.tenantID = tenantID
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
        self.usesNativeTeamsChat = usesNativeTeamsChat ?? scopes.contains { $0.lowercased().contains("api.spaces.skype.com") }
        self.baseURL = baseURL
    }

    private enum CodingKeys: String, CodingKey {
        case clientID, tenantID, scopes, allowSend, includeCalendar, includeMail, usesNativeTeamsChat, baseURL
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let scopes = try container.decode([String].self, forKey: .scopes)
        self.init(
            clientID: try container.decode(String.self, forKey: .clientID),
            tenantID: try container.decode(String.self, forKey: .tenantID),
            scopes: scopes,
            allowSend: try container.decodeIfPresent(Bool.self, forKey: .allowSend) ?? false,
            includeCalendar: try container.decodeIfPresent(Bool.self, forKey: .includeCalendar),
            includeMail: try container.decodeIfPresent(Bool.self, forKey: .includeMail),
            usesNativeTeamsChat: try container.decodeIfPresent(Bool.self, forKey: .usesNativeTeamsChat),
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

    public nonisolated var isReadOnly: Bool { !configuration.allowSend }
    public nonisolated var supportsCalendar: Bool { configuration.includeCalendar }
    public nonisolated var supportsMail: Bool { configuration.includeMail }

    private let tokenProvider: any GraphTokenProvider
    private let transport: any HTTPTransport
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

    // MARK: - Chat

    public func listConversations(
        accountID: AccountID,
        sessionGeneration: SessionGeneration
    ) async throws -> [Conversation] {
        try verifyAccount(accountID)
        let url = try endpoint(["me", "chats"], query: [("$top", "50"), ("$expand", "members")])
        let data = try await sendRequest("GET", url: url)
        let response = try decode(GraphListResponse<GraphChatDTO>.self, from: data)
        let now = Date()

        return response.value.map { dto in
            let kind: ConversationKind = dto.chatType?.lowercased() == "oneonone" ? .direct : .group
            let members = dto.members ?? []
            let participants = members.compactMap { trimmed($0.displayName) }
            let otherMembers = members.compactMap { $0.userId == profile.userID.rawValue ? nil : trimmed($0.displayName) }

            let title: String
            if let topic = trimmed(dto.topic) {
                title = topic
            } else if kind == .direct {
                title = otherMembers.first ?? participants.first ?? "Direct Chat"
            } else {
                let names = otherMembers.isEmpty ? participants : otherMembers
                if names.isEmpty {
                    title = "Group Chat"
                } else if names.count <= 3 {
                    title = names.joined(separator: ", ")
                } else {
                    title = "\(names.prefix(3).joined(separator: ", ")) +\(names.count - 3)"
                }
            }

            let updatedDate = Self.parseISO8601(dto.lastUpdatedDateTime)
            let activityDate = updatedDate ?? Self.parseISO8601(dto.createdDateTime) ?? now
            let unreadCount: Int
            if let updatedDate, let lastRead = Self.parseISO8601(dto.viewpoint?.lastMessageReadDateTime), updatedDate > lastRead {
                unreadCount = 1
            } else {
                unreadCount = 0
            }

            return Conversation(
                key: ConversationKey(accountID: profile.id, chatID: ChatID(dto.id)),
                kind: kind,
                title: title,
                subtitle: dto.chatType,
                participants: participants,
                lastActivityAt: activityDate,
                unreadCount: unreadCount
            )
        }
    }

    public func fetchMessages(
        for destination: Destination,
        limit: Int,
        before messageID: MessageID?
    ) async throws -> MessagePage {
        try verifyAccount(destination.accountID)

        let requestURL: URL
        if messageID != nil {
            guard let nextLink = nextLinkByChat[destination.chatID] else {
                return MessagePage(conversationKey: destination.conversationKey, messages: [], hasMore: false)
            }
            guard isTrustedGraphURL(nextLink) else {
                nextLinkByChat.removeValue(forKey: destination.chatID)
                throw ChatServiceError.unavailable("Rejected untrusted Graph pagination link.")
            }
            requestURL = nextLink
        } else {
            let capped = max(1, min(limit, 50))
            requestURL = try endpoint(
                ["me", "chats", destination.chatID.rawValue, "messages"],
                query: [("$top", String(capped))]
            )
        }

        let data = try await sendRequest("GET", url: requestURL)
        let response = try decode(GraphListResponse<GraphChatMessageDTO>.self, from: data)

        var parsed: [ChatMessage] = response.value.compactMap { dto in
            guard dto.messageType?.lowercased() != "systemeventmessage" else { return nil }
            let raw = dto.body?.content ?? ""
            let plain = dto.body?.contentType?.lowercased() == "html"
                ? Self.stripHTML(raw)
                : raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !plain.isEmpty else { return nil }

            return ChatMessage(
                key: MessageKey(accountID: profile.id, chatID: destination.chatID, messageID: MessageID(dto.id)),
                senderName: dto.from?.user?.displayName ?? "Unknown",
                isFromCurrentUser: dto.from?.user?.id == profile.userID.rawValue,
                body: plain,
                timestamp: Self.parseISO8601(dto.createdDateTime) ?? Date(),
                parentMessageID: dto.replyToId.map(MessageID.init)
            )
        }
        parsed.sort { $0.timestamp < $1.timestamp }

        if let rawNext = response.nextLink, let nextURL = URL(string: rawNext), isTrustedGraphURL(nextURL) {
            nextLinkByChat[destination.chatID] = nextURL
        } else {
            nextLinkByChat.removeValue(forKey: destination.chatID)
        }

        return MessagePage(
            conversationKey: destination.conversationKey,
            messages: parsed,
            hasMore: nextLinkByChat[destination.chatID] != nil
        )
    }

    public func sendReply(_ command: SendReplyCommand) async throws -> ChatMessage {
        try requireWritable("This Graph connection is in read-only mode (Chat.Read). Enable ChatMessage.Send only with tenant authorization.")
        try verifyAccount(command.destination.accountID)

        let url = try endpoint(["me", "chats", command.destination.chatID.rawValue, "messages"])
        let payload = GraphSendMessageRequest(body: GraphMessageBodyDTO(contentType: "text", content: command.body))
        let data = try await sendRequest("POST", url: url, body: payload)
        let dto = try decode(GraphChatMessageDTO.self, from: data)

        return ChatMessage(
            key: MessageKey(accountID: profile.id, chatID: command.destination.chatID, messageID: MessageID(dto.id)),
            senderName: dto.from?.user?.displayName ?? profile.userDisplayName,
            isFromCurrentUser: true,
            body: command.body,
            timestamp: Self.parseISO8601(dto.createdDateTime) ?? Date(),
            parentMessageID: command.destination.threadRootMessageID
        )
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

    // MARK: - Calendar

    public func listCalendarEvents(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        from: Date,
        to: Date
    ) async throws -> [CalendarEvent] {
        try verifyAccount(accountID)
        let url = try endpoint(["me", "calendarView"], query: [
            ("startDateTime", Self.formatISO8601(from)),
            ("endDateTime", Self.formatISO8601(to)),
            ("$top", "50"),
            ("$orderby", "start/dateTime"),
        ])
        let data = try await sendRequest("GET", url: url, headers: ["Prefer": "outlook.timezone=\"UTC\""])
        let response = try decode(GraphListResponse<GraphEventDTO>.self, from: data)
        return response.value.map(mapEvent)
    }

    public func respondToCalendarEvent(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        eventID: CalendarEventID,
        response: CalendarResponseStatus
    ) async throws -> CalendarEvent {
        try requireWritable("Calendar responses require Calendars.ReadWrite.")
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
        _ = try await sendRequest("POST", url: url, body: GraphEventRSVPRequest(sendResponse: true))

        let fetchURL = try endpoint(["me", "events", eventID.rawValue])
        let data = try await sendRequest("GET", url: fetchURL, headers: ["Prefer": "outlook.timezone=\"UTC\""])
        var event = mapEvent(try decode(GraphEventDTO.self, from: data))
        event.responseStatus = response
        return event
    }

    public func createCalendarEvent(_ request: CreateCalendarEventRequest) async throws -> CalendarEvent {
        try requireWritable("Creating calendar events requires Calendars.ReadWrite.")
        try verifyAccount(request.accountID)
        let url = try endpoint(["me", "events"])
        let payload = GraphCreateEventRequest(
            subject: request.subject,
            start: GraphDateTimeDTO(dateTime: Self.formatISO8601(request.start), timeZone: "UTC"),
            end: GraphDateTimeDTO(dateTime: Self.formatISO8601(request.end), timeZone: "UTC"),
            isAllDay: request.isAllDay,
            location: request.location.map { GraphLocationDTO(displayName: $0) },
            body: GraphMessageBodyDTO(contentType: "text", content: request.notes),
            attendees: request.attendeeEmails.map {
                GraphAttendeeInputDTO(emailAddress: GraphEmailAddressDTO(name: $0, address: $0), type: "required")
            },
            isOnlineMeeting: request.isOnlineMeeting
        )
        let data = try await sendRequest("POST", url: url, body: payload)
        return mapEvent(try decode(GraphEventDTO.self, from: data))
    }

    public func deleteCalendarEvent(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        eventID: CalendarEventID
    ) async throws {
        try requireWritable("Deleting calendar events requires Calendars.ReadWrite.")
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
        let url = try endpoint(["me", "mailFolders"], query: [("$top", "30")])
        let data = try await sendRequest("GET", url: url)
        let response = try decode(GraphListResponse<GraphMailFolderDTO>.self, from: data)
        return response.value.map { dto in
            let name = dto.displayName ?? "Folder"
            return MailFolder(
                id: MailFolderID(dto.id),
                accountID: profile.id,
                kind: MailFolderKind.infer(from: name),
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
        limit: Int
    ) async throws -> [MailMessage] {
        try verifyAccount(accountID)
        let capped = max(1, min(limit, 50))
        let url = try endpoint(["me", "mailFolders", folderID.rawValue, "messages"], query: [
            ("$top", String(capped)),
            ("$orderby", "receivedDateTime desc"),
            ("$select", "id,conversationId,subject,from,toRecipients,ccRecipients,receivedDateTime,bodyPreview,body,isRead,flag,hasAttachments,importance,parentFolderId"),
        ])
        let data = try await sendRequest("GET", url: url)
        let response = try decode(GraphListResponse<GraphMailMessageDTO>.self, from: data)
        return response.value.map { mapMail($0, fallbackFolderID: folderID) }
    }

    public func setMailRead(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        messageID: MailMessageID,
        isRead: Bool
    ) async throws -> MailMessage {
        try requireWritable("Updating mail requires Mail.ReadWrite.")
        try verifyAccount(accountID)
        let url = try endpoint(["me", "messages", messageID.rawValue])
        let data = try await sendRequest("PATCH", url: url, body: GraphMailReadPatch(isRead: isRead))
        return mapMail(try decode(GraphMailMessageDTO.self, from: data), fallbackFolderID: .inbox)
    }

    public func setMailFlagged(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        messageID: MailMessageID,
        isFlagged: Bool
    ) async throws -> MailMessage {
        try requireWritable("Updating mail requires Mail.ReadWrite.")
        try verifyAccount(accountID)
        let url = try endpoint(["me", "messages", messageID.rawValue])
        let body = GraphMailFlagPatch(flag: GraphMailFlagDTO(flagStatus: isFlagged ? "flagged" : "notFlagged"))
        let data = try await sendRequest("PATCH", url: url, body: body)
        return mapMail(try decode(GraphMailMessageDTO.self, from: data), fallbackFolderID: .inbox)
    }

    public func moveMailMessage(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        messageID: MailMessageID,
        toFolderID: MailFolderID
    ) async throws -> MailMessage {
        try requireWritable("Moving mail requires Mail.ReadWrite.")
        try verifyAccount(accountID)
        let url = try endpoint(["me", "messages", messageID.rawValue, "move"])
        let data = try await sendRequest("POST", url: url, body: GraphMailMoveRequest(destinationId: toFolderID.rawValue))
        return mapMail(try decode(GraphMailMessageDTO.self, from: data), fallbackFolderID: toFolderID)
    }

    public func deleteMailMessage(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        messageID: MailMessageID
    ) async throws {
        try requireWritable("Deleting mail requires Mail.ReadWrite.")
        try verifyAccount(accountID)
        let url = try endpoint(["me", "messages", messageID.rawValue])
        _ = try await sendRequest("DELETE", url: url)
    }

    public func sendMail(_ command: SendMailCommand) async throws -> MailMessage {
        try requireWritable("Sending mail requires Mail.Send.")
        try verifyAccount(command.accountID)

        if let replyID = command.replyToMessageID {
            let url = try endpoint(["me", "messages", replyID.rawValue, "reply"])
            _ = try await sendRequest("POST", url: url, body: GraphMailReplyRequest(comment: command.body))
        } else {
            let url = try endpoint(["me", "sendMail"])
            let payload = GraphSendMailRequest(
                message: GraphOutgoingMailDTO(
                    subject: command.subject,
                    body: GraphMessageBodyDTO(contentType: "text", content: command.body),
                    toRecipients: command.to.map { GraphRecipientDTO(emailAddress: GraphEmailAddressDTO(name: nil, address: $0)) },
                    ccRecipients: command.cc.map { GraphRecipientDTO(emailAddress: GraphEmailAddressDTO(name: nil, address: $0)) }
                ),
                saveToSentItems: true
            )
            _ = try await sendRequest("POST", url: url, body: payload)
        }

        return MailMessage(
            key: MailMessageKey(accountID: profile.id, messageID: MailMessageID("sent-\(UUID().uuidString)")),
            folderID: .sent,
            subject: command.subject,
            from: MailAddress(name: profile.userDisplayName, address: profile.userDisplayName),
            to: command.to.map { MailAddress(name: $0, address: $0) },
            cc: command.cc.map { MailAddress(name: $0, address: $0) },
            receivedAt: Date(),
            bodyPreview: String(command.body.prefix(120)),
            bodyText: command.body,
            isRead: true
        )
    }

    // MARK: - Helpers

    private func verifyAccount(_ accountID: AccountID) throws {
        try Task.checkCancellation()
        guard accountID == profile.id else {
            throw ChatServiceError.unavailable("Account mismatch for Graph service.")
        }
    }

    private func requireWritable(_ message: String) throws {
        guard configuration.allowSend else {
            throw ChatServiceError.readOnlyMode(message)
        }
    }

    private func endpoint(_ path: [String], query: [(String, String)] = []) throws -> URL {
        let base = path.reduce(configuration.baseURL) { $0.appendingPathComponent($1) }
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
        headers: [String: String] = [:]
    ) async throws -> Data {
        let token = try await tokenProvider.accessToken(for: profile.id)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if configuration.clientID == EntraOAuthConfiguration.microsoftTeamsClientID {
            request.setValue(EntraOAuthConfiguration.microsoftTeamsUserAgent, forHTTPHeaderField: "User-Agent")
            request.setValue(UUID().uuidString.lowercased(), forHTTPHeaderField: "client-request-id")
        }
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(AnyEncodable(body))
        }

        let (data, httpResponse) = try await transport.send(request)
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

    private func mapEvent(_ dto: GraphEventDTO) -> CalendarEvent {
        let now = Date()
        let start = Self.parseGraphDateTime(dto.start?.dateTime) ?? now
        let end = Self.parseGraphDateTime(dto.end?.dateTime) ?? start.addingTimeInterval(1800)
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
        let toAddrs = (dto.toRecipients ?? []).compactMap { r -> MailAddress? in
            guard let addr = r.emailAddress?.address else { return nil }
            return MailAddress(name: r.emailAddress?.name ?? addr, address: addr)
        }
        let ccAddrs = (dto.ccRecipients ?? []).compactMap { r -> MailAddress? in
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
            to: toAddrs,
            cc: ccAddrs,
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

    private static func parseGraphDateTime(_ value: String?) -> Date? {
        guard let value else { return nil }
        if let parsed = parseISO8601(value) { return parsed }
        // Graph calendarView with Prefer: outlook.timezone="UTC" may omit trailing Z.
        return parseISO8601(value.hasSuffix("Z") ? value : "\(value)Z")
    }

    private func isTrustedGraphURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" &&
        url.host?.lowercased() == configuration.baseURL.host?.lowercased()
    }

    public static func stripHTML(_ html: String) -> String {
        var normalized = html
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

private struct AnyEncodable: Encodable {
    private let encodeImpl: (Encoder) throws -> Void
    init(_ value: any Encodable) { self.encodeImpl = value.encode }
    func encode(to encoder: Encoder) throws { try encodeImpl(encoder) }
}

// MARK: - Graph DTOs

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
}

private struct GraphChatMemberDTO: Decodable {
    let displayName: String?
    let userId: String?
}

private struct GraphChatViewpointDTO: Decodable {
    let lastMessageReadDateTime: String?
}

private struct GraphChatMessageDTO: Decodable {
    let id: String
    let messageType: String?
    let replyToId: String?
    let createdDateTime: String?
    let from: GraphFromDTO?
    let body: GraphMessageBodyDTO?
}

private struct GraphFromDTO: Decodable { let user: GraphUserDTO? }
private struct GraphUserDTO: Decodable { let id: String?; let displayName: String? }
private struct GraphMessageBodyDTO: Codable { let contentType: String?; let content: String? }
private struct GraphSendMessageRequest: Encodable { let body: GraphMessageBodyDTO }

// Calendar DTOs
private struct GraphDateTimeDTO: Codable { let dateTime: String?; let timeZone: String? }
private struct GraphLocationDTO: Codable { let displayName: String? }
private struct GraphEmailAddressDTO: Codable { let name: String?; let address: String? }
private struct GraphRecipientDTO: Codable { let emailAddress: GraphEmailAddressDTO? }
private struct GraphResponseStatusDTO: Decodable { let response: String? }
private struct GraphOnlineMeetingDTO: Decodable { let joinUrl: String? }
private struct GraphAttendeeDTO: Decodable { let emailAddress: GraphEmailAddressDTO?; let status: GraphResponseStatusDTO? }
private struct GraphAttendeeInputDTO: Encodable { let emailAddress: GraphEmailAddressDTO; let type: String }
private struct GraphEventRSVPRequest: Encodable { let sendResponse: Bool }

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
}

// Mail DTOs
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

private struct GraphMailReadPatch: Encodable { let isRead: Bool }
private struct GraphMailFlagPatch: Encodable { let flag: GraphMailFlagDTO }
private struct GraphMailMoveRequest: Encodable { let destinationId: String }
private struct GraphMailReplyRequest: Encodable { let comment: String }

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
