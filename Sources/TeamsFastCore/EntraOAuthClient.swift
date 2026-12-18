import CryptoKit
import Foundation
import Security

public struct PKCEChallenge: Equatable, Sendable {
    public let verifier: String
    public let challenge: String
    public let method: String
    public let state: String

    public init(verifier: String, challenge: String, method: String = "S256", state: String) {
        self.verifier = verifier
        self.challenge = challenge
        self.method = method
        self.state = state
    }

    public static func generate() throws -> PKCEChallenge {
        let verifier = try randomBase64URL(byteCount: 32)
        let challenge = Self.challenge(forVerifier: verifier)
        let state = try randomBase64URL(byteCount: 16)
        return PKCEChallenge(verifier: verifier, challenge: challenge, method: "S256", state: state)
    }

    public static func challenge(forVerifier verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URLEncode(Data(digest))
    }

    private static func randomBase64URL(byteCount: Int) throws -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        guard status == errSecSuccess else {
            throw EntraOAuthError.invalidConfiguration("Failed to generate cryptographically secure random bytes (OSStatus \(status)).")
        }
        return base64URLEncode(Data(bytes))
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

public struct EntraOAuthConfiguration: Equatable, Sendable {
    public let clientID: String
    public let tenantID: String
    public let redirectURI: URL
    public let scopes: [String]
    public let authorityHost: String
    public let graphBaseURL: URL

    public static let defaultTenantID = "organizations"
    public static let microsoftTeamsClientID = "1fec8e78-bce4-4aaf-ab1b-5451cc387264"
    public static let microsoftTeamsRedirectURI = URL(string: "https://login.microsoftonline.com/common/oauth2/nativeclient")!
    public static let teamsFastRedirectURI = URL(string: "teamslite://auth/callback")!
    public static let defaultRedirectURI = microsoftTeamsRedirectURI
    public static let defaultGraphBaseURL = URL(string: "https://graph.microsoft.com/v1.0")!
    public static let microsoftTeamsUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36 Edg/157.0.0.0 Teams/26304.1206.5384.1209/50"
    public static let microsoftTeamsScopes = ["offline_access", "https://api.spaces.skype.com/.default"]
    public static let microsoftTeamsPresenceScopes = ["offline_access", "https://presence.teams.microsoft.com/.default"]
    public static let microsoftTeamsPresenceBaseURL = URL(string: "https://teams.cloud.microsoft/ups/global/")!

    public init(
        clientID: String = EntraOAuthConfiguration.microsoftTeamsClientID,
        tenantID: String = EntraOAuthConfiguration.defaultTenantID,
        redirectURI: URL = EntraOAuthConfiguration.defaultRedirectURI,
        scopes: [String] = EntraOAuthConfiguration.microsoftTeamsScopes,
        authorityHost: String = "login.microsoftonline.com",
        graphBaseURL: URL = EntraOAuthConfiguration.defaultGraphBaseURL
    ) {
        self.clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let tenant = tenantID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.tenantID = tenant.isEmpty ? Self.defaultTenantID : tenant
        self.redirectURI = redirectURI
        self.scopes = scopes
        self.authorityHost = authorityHost
        self.graphBaseURL = graphBaseURL
    }

    public func graphConfiguration(
        for profile: AccountProfile,
        allowSend: Bool,
        includeCalendar: Bool? = nil,
        includeMail: Bool? = nil,
        includeChannels: Bool? = nil
    ) -> GraphClientConfiguration {
        GraphClientConfiguration(
            clientID: clientID,
            tenantID: profile.tenantID.rawValue,
            scopes: scopes,
            allowSend: allowSend,
            includeCalendar: includeCalendar,
            includeMail: includeMail,
            includeChannels: includeChannels,
            baseURL: graphBaseURL
        )
    }

    fileprivate func endpoint(_ operation: String, queryItems: [URLQueryItem]? = nil) throws -> URL {
        guard !clientID.isEmpty else {
            throw EntraOAuthError.invalidConfiguration("Enter the Application (client) ID for teams-fast.")
        }
        guard tenantID.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9.-]*/) != nil else {
            throw EntraOAuthError.invalidConfiguration("Enter a tenant ID or domain, or leave it blank for automatic selection.")
        }
        var components = URLComponents()
        components.scheme = "https"
        components.host = authorityHost
        components.path = "/\(tenantID)/oauth2/v2.0/\(operation)"
        components.queryItems = queryItems
        // Form decoders read unescaped '+' in email aliases as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else {
            throw EntraOAuthError.invalidConfiguration("Invalid Entra endpoint.")
        }
        return url
    }

    public static func scopes(
        allowSend: Bool,
        includeCalendar: Bool = false,
        includeMail: Bool = false,
        includeChannels: Bool = false,
        includePresence: Bool = false,
        syncReadState: Bool = false,
        allowKeepGreen: Bool = false
    ) -> [String] {
        let chat = allowSend && syncReadState ? "Chat.ReadWrite" : "Chat.Read"
        var result = ["offline_access", "User.Read", "User.ReadBasic.All", chat]
        if includePresence { result.append("Presence.Read.All") }
        if allowSend {
            result.append("ChatMessage.Send")
            if allowKeepGreen {
                if !includePresence { result.append("Presence.Read") }
                result.append("Presence.ReadWrite")
            }
        }
        if includeChannels {
            result += ["Team.ReadBasic.All", "Channel.ReadBasic.All", "ChannelMessage.Read.All"]
            if allowSend { result += ["ChannelMessage.Send", "ChannelMember.Read.All"] }
        }
        if includeCalendar {
            result.append(allowSend ? "Calendars.ReadWrite" : "Calendars.Read")
        }
        if includeMail {
            if allowSend {
                result.append(contentsOf: ["Mail.ReadWrite", "Mail.Send"])
            } else {
                result.append("Mail.Read")
            }
        }
        return result
    }
}

public enum EntraOAuthError: Error, Equatable, Sendable, LocalizedError {
    case invalidConfiguration(String)
    case invalidCallback
    case stateMismatch
    case missingAuthorizationCode
    case authorizationDenied(code: String, description: String?)
    case tokenExchangeFailed(Int, String)
    case refreshUnavailable(String)
    case profileLookupFailed(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let reason):
            return reason
        case .invalidCallback:
            return "The sign-in response didn't match the registered callback for teams-fast."
        case .stateMismatch:
            return "Sign-in response state did not match the request."
        case .missingAuthorizationCode:
            return "Sign-in callback did not include an authorization code."
        case .authorizationDenied(let code, let description):
            if let description, !description.isEmpty {
                return "\(code): \(description)"
            }
            return "Authorization denied (\(code))."
        case .tokenExchangeFailed(let status, let message):
            return "Token exchange failed (HTTP \(status)): \(message)"
        case .refreshUnavailable(let reason):
            return reason
        case .profileLookupFailed(let status):
            return "Failed to verify Microsoft Graph user profile (HTTP \(status))."
        }
    }
}

public struct VerifiedGraphUser: Equatable, Sendable, Codable {
    public let id: String
    public let displayName: String
    public let userPrincipalName: String?
    public let mail: String?

    public init(id: String, displayName: String, userPrincipalName: String? = nil, mail: String? = nil) {
        self.id = id
        self.displayName = displayName
        self.userPrincipalName = userPrincipalName
        self.mail = mail
    }
}

private struct GraphOrganization: Decodable {
    let id: UUID
    let displayName: String?
}

public struct EntraTokenResponse: Equatable, Sendable, Decodable {
    public let accessToken: String
    public let refreshToken: String?
    public let expiresIn: Int?
    public let scope: String?
    public let tokenType: String?

    public init(
        accessToken: String,
        refreshToken: String? = nil,
        expiresIn: Int? = nil,
        scope: String? = nil,
        tokenType: String? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresIn = expiresIn
        self.scope = scope
        self.tokenType = tokenType
    }

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case scope
        case tokenType = "token_type"
    }
}

public struct EntraOAuthClient: Sendable {
    private let transport: any HTTPTransport
    private let now: @Sendable () -> Date

    public init(
        transport: any HTTPTransport = URLSessionHTTPTransport(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.transport = transport
        self.now = now
    }

    public func authorizationURL(
        configuration: EntraOAuthConfiguration,
        pkce: PKCEChallenge,
        loginHint: String? = nil
    ) throws -> URL {
        var queryItems = [
            URLQueryItem(name: "client_id", value: configuration.clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: configuration.redirectURI.absoluteString),
            URLQueryItem(name: "response_mode", value: "query"),
            URLQueryItem(name: "scope", value: configuration.scopes.joined(separator: " ")),
            URLQueryItem(name: "state", value: pkce.state),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: pkce.method),
            URLQueryItem(name: "haschrome", value: "1"),
        ]
        queryItems.append(contentsOf: Self.msalQueryItems())
        if let hint = loginHint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty {
            queryItems.append(URLQueryItem(name: "login_hint", value: hint))
        } else {
            queryItems.append(URLQueryItem(name: "prompt", value: "select_account"))
        }

        return try configuration.endpoint("authorize", queryItems: queryItems)
    }

    public func parseCallbackURL(
        _ callbackURL: URL,
        expectedState: String,
        redirectURI: URL = EntraOAuthConfiguration.defaultRedirectURI
    ) throws -> String {
        guard var components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false) else {
            throw EntraOAuthError.invalidCallback
        }
        let items = components.queryItems ?? []
        components.query = nil
        if components.fragment == "" { components.fragment = nil }
        guard components.url == redirectURI else { throw EntraOAuthError.invalidCallback }
        var query: [String: String] = [:]
        for item in items {
            guard query[item.name] == nil else { throw EntraOAuthError.invalidCallback }
            query[item.name] = item.value ?? ""
        }

        if let state = query["state"], state != expectedState {
            throw EntraOAuthError.stateMismatch
        }
        if let errorCode = query["error"], !errorCode.isEmpty {
            throw EntraOAuthError.authorizationDenied(
                code: errorCode,
                description: query["error_description"]
            )
        }

        guard query["state"] != nil else {
            throw EntraOAuthError.stateMismatch
        }

        guard let code = query["code"], !code.isEmpty else {
            throw EntraOAuthError.missingAuthorizationCode
        }
        return code
    }

    public func exchangeCode(
        _ code: String,
        pkce: PKCEChallenge,
        configuration: EntraOAuthConfiguration
    ) async throws -> EntraTokenResponse {
        let params: [(String, String)] = [
            ("grant_type", "authorization_code"),
            ("client_id", configuration.clientID),
            ("code", code),
            ("redirect_uri", configuration.redirectURI.absoluteString),
            ("code_verifier", pkce.verifier),
            ("scope", configuration.scopes.joined(separator: " ")),
        ]
        return try await postTokenRequest(parameters: params, configuration: configuration)
    }

    public func refreshTokens(
        refreshToken: String,
        configuration: EntraOAuthConfiguration
    ) async throws -> EntraTokenResponse {
        let trimmed = refreshToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw EntraOAuthError.refreshUnavailable("No refresh token available — please sign in again.")
        }
        let params: [(String, String)] = [
            ("grant_type", "refresh_token"),
            ("client_id", configuration.clientID),
            ("refresh_token", trimmed),
            ("scope", configuration.scopes.joined(separator: " ")),
        ]
        return try await postTokenRequest(parameters: params, configuration: configuration)
    }

    public func fetchVerifiedUserProfile(
        accessToken: String,
        graphBaseURL: URL = EntraOAuthConfiguration.defaultGraphBaseURL
    ) async throws -> VerifiedGraphUser {
        try await fetchProfileData(
            from: graphBaseURL.appendingPathComponent("me"),
            fields: "id,displayName,userPrincipalName,mail",
            accessToken: accessToken
        )
    }

    public func fetchAccountProfile(
        accountID: AccountID,
        accessToken: String,
        configuration: EntraOAuthConfiguration,
        workspaceLabel: String,
        badgeTone: AccountBadgeTone
    ) async throws -> AccountProfile {
        if configuration.scopes.contains(where: { $0.lowercased().contains("api.spaces.skype.com") }) {
            guard let identity = Self.nativeTeamsIdentity(fromAccessToken: accessToken) else {
                throw EntraOAuthError.invalidConfiguration("The Teams token did not contain the required user and organization claims.")
            }
            if let requestedID = UUID(uuidString: configuration.tenantID), requestedID.uuidString.lowercased() != identity.tenantID {
                throw EntraOAuthError.invalidConfiguration("Microsoft returned a different organization than the requested tenant.")
            }
            let label = workspaceLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            return AccountProfile(
                id: accountID,
                displayName: label.isEmpty ? identity.displayName : label,
                userDisplayName: identity.displayName,
                userEmail: identity.email,
                userID: UserID(identity.userID),
                tenantID: TenantID(identity.tenantID),
                tenantName: configuration.tenantID == EntraOAuthConfiguration.defaultTenantID ? "Microsoft Teams" : configuration.tenantID,
                badgeTone: badgeTone
            )
        }

        let user = try await fetchVerifiedUserProfile(accessToken: accessToken, graphBaseURL: configuration.graphBaseURL)

        // A guest’s home domain may differ from the tenant in the token.
        let tokenTenantID = Self.tenantID(fromAccessToken: accessToken)
        let organizations: GraphListResponse<GraphOrganization>?
        if tokenTenantID == nil {
            organizations = try? await fetchProfileData(
                from: configuration.graphBaseURL.appendingPathComponent("organization"),
                fields: "id,displayName",
                accessToken: accessToken,
                timeout: 5
            )
            try Task.checkCancellation()
        } else {
            organizations = nil
        }
        let organization = organizations?.value.count == 1 ? organizations?.value.first : nil
        let resolvedOrganizationID = tokenTenantID.flatMap(UUID.init(uuidString:)) ?? organization?.id
        if let requestedID = UUID(uuidString: configuration.tenantID),
           let resolvedOrganizationID, requestedID != resolvedOrganizationID {
            throw EntraOAuthError.invalidConfiguration("Microsoft returned a different organization than the requested tenant.")
        }

        let tenantID = resolvedOrganizationID?.uuidString.lowercased() ?? configuration.tenantID
        let organizationName = organization?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let label = workspaceLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = user.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let userName = name.isEmpty ? (user.userPrincipalName ?? "Work account") : name
        let tenantName: String
        if !organizationName.isEmpty {
            tenantName = organizationName
        } else if [EntraOAuthConfiguration.defaultTenantID, "common"].contains(tenantID.lowercased()) {
            tenantName = "Work or school"
        } else {
            tenantName = tenantID
        }
        return AccountProfile(
            id: accountID,
            displayName: label.isEmpty ? userName : label,
            userDisplayName: userName,
            userEmail: user.mail ?? user.userPrincipalName,
            userID: UserID(user.id),
            tenantID: TenantID(tenantID),
            tenantName: tenantName,
            badgeTone: badgeTone
        )
    }

    public func makeCredentials(
        accountID: AccountID,
        tenantID: TenantID,
        userID: UserID,
        tokenResponse: EntraTokenResponse,
        fallbackRefreshToken: String? = nil,
        fallbackScopes: [String] = []
    ) -> StoredAccountCredentials {
        // Match the whole-second ISO 8601 dates stored in Keychain.
        let expiresAt = tokenResponse.expiresIn.map {
            Date(timeIntervalSince1970: floor(now().timeIntervalSince1970) + Double($0))
        }
        let resolvedScopes: [String]
        if let scopeString = tokenResponse.scope?.trimmingCharacters(in: .whitespacesAndNewlines), !scopeString.isEmpty {
            resolvedScopes = scopeString.split(whereSeparator: \.isWhitespace).map(String.init)
        } else {
            resolvedScopes = fallbackScopes
        }
        return StoredAccountCredentials(
            accountID: accountID,
            tenantID: tenantID,
            userID: userID,
            accessToken: tokenResponse.accessToken,
            refreshToken: tokenResponse.refreshToken ?? fallbackRefreshToken,
            expiresAt: expiresAt,
            scopes: resolvedScopes
        )
    }

    struct NativeTeamsIdentity: Equatable {
        let tenantID: String
        let userID: String
        let displayName: String
        let email: String?
    }

    static func nativeTeamsIdentity(fromAccessToken accessToken: String) -> NativeTeamsIdentity? {
        struct Claims: Decodable {
            let tid: String?
            let oid: String?
            let name: String?
            let uniqueName: String?
            let upn: String?
            let preferredUsername: String?
            let email: String?

            enum CodingKeys: String, CodingKey {
                case tid, oid, name, upn, email
                case uniqueName = "unique_name"
                case preferredUsername = "preferred_username"
            }
        }
        guard let data = jwtPayload(from: accessToken),
              let claims = try? JSONDecoder().decode(Claims.self, from: data),
              let tid = claims.tid.flatMap({ UUID(uuidString: $0) })?.uuidString.lowercased(),
              let oid = claims.oid, !oid.isEmpty
        else { return nil }
        let name = [claims.name, claims.uniqueName, claims.upn, claims.preferredUsername]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? "Work account"
        let email = [claims.email, claims.preferredUsername, claims.uniqueName, claims.upn]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { $0.contains("@") && !$0.localizedCaseInsensitiveContains("#EXT#") }
        return NativeTeamsIdentity(tenantID: tid, userID: oid, displayName: name, email: email)
    }

    static func tenantID(fromAccessToken accessToken: String) -> String? {
        struct Claims: Decodable { let tid: String? }
        guard let data = jwtPayload(from: accessToken),
              let claims = try? JSONDecoder().decode(Claims.self, from: data),
              let tid = claims.tid,
              UUID(uuidString: tid) != nil
        else { return nil }
        return tid.lowercased()
    }

    private static func jwtPayload(from accessToken: String) -> Data? {
        let segments = accessToken.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 3 else { return nil }
        var payload = String(segments[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        return Data(base64Encoded: payload)
    }

    private func fetchProfileData<T: Decodable>(
        from url: URL,
        fields: String,
        accessToken: String,
        timeout: TimeInterval = 60
    ) async throws -> T {
        let requestURL = url.appending(queryItems: [URLQueryItem(name: "$select", value: fields)])
        var request = URLRequest(url: requestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await transport.send(request)
        guard (200..<300).contains(response.statusCode),
              let value = try? JSONDecoder().decode(T.self, from: data)
        else {
            throw EntraOAuthError.profileLookupFailed(response.statusCode)
        }
        return value
    }

    private func postTokenRequest(
        parameters: [(String, String)],
        configuration: EntraOAuthConfiguration
    ) async throws -> EntraTokenResponse {
        let url = try configuration.endpoint("token")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(UUID().uuidString.lowercased(), forHTTPHeaderField: "client-request-id")
        request.setValue("true", forHTTPHeaderField: "return-client-request-id")
        request.setValue(Self.msalSKU, forHTTPHeaderField: "x-client-SKU")
        request.setValue(Self.msalVersion, forHTTPHeaderField: "x-client-VER")
        request.setValue(ProcessInfo.processInfo.operatingSystemVersionString, forHTTPHeaderField: "x-client-OS")
        request.setValue(Self.msalCPU, forHTTPHeaderField: "x-client-CPU")
        request.setValue(Self.oneAuthVersion, forHTTPHeaderField: "X-OneAuth-Version")
        request.setValue("OneAuth/\(Self.oneAuthVersion) (macOS)", forHTTPHeaderField: "User-Agent")
        request.httpBody = Data(Self.formURLEncode(parameters).utf8)

        let (data, response) = try await transport.send(request)
        guard (200..<300).contains(response.statusCode) else {
            let errorDetail = Self.extractOAuthErrorDetail(from: data) ?? "HTTP \(response.statusCode)"
            throw EntraOAuthError.tokenExchangeFailed(response.statusCode, errorDetail)
        }

        do {
            return try JSONDecoder().decode(EntraTokenResponse.self, from: data)
        } catch {
            throw EntraOAuthError.tokenExchangeFailed(response.statusCode, "Invalid token response payload.")
        }
    }

    private static let msalSKU = "MSAL.xplat.macOS"
    private static let msalVersion = "0.20.6"
    private static let oneAuthVersion = "11.2.3"
    private static let msalCPU: String = {
        #if arch(arm64)
        "arm64"
        #else
        "x64"
        #endif
    }()

    private static func msalQueryItems() -> [URLQueryItem] {
        [
            URLQueryItem(name: "client-request-id", value: UUID().uuidString.lowercased()),
            URLQueryItem(name: "return-client-request-id", value: "true"),
            URLQueryItem(name: "x-client-SKU", value: msalSKU),
            URLQueryItem(name: "x-client-VER", value: msalVersion),
            URLQueryItem(name: "x-client-OS", value: ProcessInfo.processInfo.operatingSystemVersionString),
            URLQueryItem(name: "x-client-CPU", value: msalCPU),
        ]
    }

    private static func formURLEncode(_ parameters: [(String, String)]) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?")
        return parameters.map { key, value in
            let encodedKey = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let encodedValue = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(encodedKey)=\(encodedValue)"
        }.joined(separator: "&")
    }

    private static func extractOAuthErrorDetail(from data: Data) -> String? {
        struct OAuthErrorPayload: Decodable {
            let error: String?
            let errorDescription: String?

            enum CodingKeys: String, CodingKey {
                case error
                case errorDescription = "error_description"
            }
        }
        guard let payload = try? JSONDecoder().decode(OAuthErrorPayload.self, from: data) else {
            return nil
        }
        if let desc = payload.errorDescription, !desc.isEmpty {
            return desc
        }
        return payload.error
    }
}

public actor RefreshingGraphTokenProvider: GraphTokenProvider {
    fileprivate enum Resource: Hashable, Sendable {
        case session, graph, presence

        var title: String {
            switch self {
            case .session: "Session"
            case .graph: "Microsoft Graph"
            case .presence: "Teams presence"
            }
        }
    }

    private let store: any CredentialStore
    private let configuration: EntraOAuthConfiguration
    private let oauthClient: EntraOAuthClient
    private let expirySkewSeconds: TimeInterval
    private let now: @Sendable () -> Date
    private let nativeTeams: Bool

    public init(
        store: any CredentialStore,
        configuration: EntraOAuthConfiguration,
        oauthClient: EntraOAuthClient = EntraOAuthClient(),
        expirySkewSeconds: TimeInterval = 60,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.configuration = configuration
        self.oauthClient = oauthClient
        self.expirySkewSeconds = expirySkewSeconds
        self.now = now
        self.nativeTeams = configuration.scopes.contains { $0.lowercased().contains("api.spaces.skype.com") }
    }

    // A native account has several audiences but only one rotating refresh token.
    // Keep resource tokens in memory and serialize refreshes for each account.
    private var cachedTokens: [AccountID: [Resource: (token: String, expiry: Date)]] = [:]
    private var refreshes: [AccountID: (resource: Resource, task: Task<String, Error>)] = [:]

    public func accessToken(for accountID: AccountID) async throws -> String {
        try await token(for: accountID, resource: .session)
    }

    public func accessToken(for accountID: AccountID, resource: GraphTokenResource) async throws -> String {
        let resolved: Resource = switch resource {
        case .graph: .graph
        case .presence: .presence
        }
        return try await token(for: accountID, resource: resolved)
    }

    fileprivate func token(for accountID: AccountID, resource requested: Resource) async throws -> String {
        try Task.checkCancellation()
        guard let credentials = try store.load(for: accountID), credentials.accountID == accountID else {
            throw ChatServiceError.unavailable("Sign-in required for this account.")
        }

        let resource = requested == .session || nativeTeams ? requested : .session
        let checkDate = now().addingTimeInterval(expirySkewSeconds)
        if resource == .session {
            let primary = credentials.accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
            if !primary.isEmpty && !credentials.isExpired(asOf: checkDate) { return primary }
        } else if let cached = cachedTokens[accountID]?[resource], cached.expiry > checkDate {
            return cached.token
        }
        if let pending = refreshes[accountID] {
            if pending.resource == resource { return try await pending.task.value }
            _ = await pending.task.result
            return try await token(for: accountID, resource: requested)
        }
        guard let refreshToken = credentials.refreshToken?.trimmingCharacters(in: .whitespacesAndNewlines),
              !refreshToken.isEmpty else {
            throw ChatServiceError.unavailable("Please sign in again to refresh this account.")
        }
        let scopes: [String]? = switch resource {
        case .session: nil
        case .graph: ["offline_access", "https://graph.microsoft.com/.default"]
        case .presence: EntraOAuthConfiguration.microsoftTeamsPresenceScopes
        }
        let task = Task<String, Error> {
            defer { refreshes[accountID] = nil }
            let requestConfiguration = scopes.map {
                EntraOAuthConfiguration(
                    clientID: configuration.clientID,
                    tenantID: configuration.tenantID,
                    scopes: $0,
                    authorityHost: configuration.authorityHost
                )
            } ?? configuration
            do {
                let response = try await oauthClient.refreshTokens(
                    refreshToken: refreshToken,
                    configuration: requestConfiguration
                )
                guard try store.reload(for: accountID) == credentials else { throw CancellationError() }
                let access = response.accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !access.isEmpty else { throw ChatServiceError.unavailable("Missing access token.") }
                if resource == .session {
                    try store.save(oauthClient.makeCredentials(
                        accountID: accountID,
                        tenantID: credentials.tenantID,
                        userID: credentials.userID,
                        tokenResponse: response,
                        fallbackRefreshToken: refreshToken,
                        fallbackScopes: credentials.scopes
                    ))
                } else {
                    if let rotated = response.refreshToken, rotated != refreshToken {
                        try store.save(StoredAccountCredentials(
                            accountID: accountID, tenantID: credentials.tenantID, userID: credentials.userID,
                            accessToken: credentials.accessToken, refreshToken: rotated,
                            expiresAt: credentials.expiresAt, scopes: credentials.scopes
                        ))
                    }
                    if let seconds = response.expiresIn {
                        cachedTokens[accountID, default: [:]][resource] = (access, now().addingTimeInterval(TimeInterval(seconds)))
                    }
                }
                return access
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw ChatServiceError.unavailable("\(resource.title) refresh failed. Please sign in again (\(error.localizedDescription)).")
            }
        }
        refreshes[accountID] = (resource, task)
        return try await task.value
    }
}

struct SupplementalGraphTokenProvider: GraphTokenProvider {
    let session: RefreshingGraphTokenProvider

    func accessToken(for accountID: AccountID) async throws -> String {
        try await session.token(for: accountID, resource: .graph)
    }

    func accessToken(for accountID: AccountID, resource: GraphTokenResource) async throws -> String {
        switch resource {
        case .graph: try await session.token(for: accountID, resource: .graph)
        case .presence: try await session.token(for: accountID, resource: .presence)
        }
    }
}
