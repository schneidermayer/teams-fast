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

    public static let defaultRedirectURI = URL(string: "teamslite://auth/callback")!
    public static let defaultGraphBaseURL = URL(string: "https://graph.microsoft.com/v1.0")!

    public init(
        clientID: String,
        tenantID: String,
        redirectURI: URL = EntraOAuthConfiguration.defaultRedirectURI,
        scopes: [String] = EntraOAuthConfiguration.scopes(allowSend: false),
        authorityHost: String = "login.microsoftonline.com",
        graphBaseURL: URL = EntraOAuthConfiguration.defaultGraphBaseURL
    ) {
        self.clientID = clientID
        self.tenantID = tenantID
        self.redirectURI = redirectURI
        self.scopes = scopes
        self.authorityHost = authorityHost
        self.graphBaseURL = graphBaseURL
    }

    public static func scopes(
        allowSend: Bool,
        includeCalendar: Bool = false,
        includeMail: Bool = false
    ) -> [String] {
        var result = ["offline_access", "User.Read", "Chat.Read"]
        if allowSend {
            result.append("ChatMessage.Send")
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

    public init(id: String, displayName: String, userPrincipalName: String? = nil) {
        self.id = id
        self.displayName = displayName
        self.userPrincipalName = userPrincipalName
    }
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
        let clientID = configuration.clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let tenantID = configuration.tenantID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty, !tenantID.isEmpty else {
            throw EntraOAuthError.invalidConfiguration("Client ID and Tenant ID are required.")
        }

        var components = URLComponents()
        components.scheme = "https"
        components.host = configuration.authorityHost
        components.path = "/\(tenantID)/oauth2/v2.0/authorize"
        var queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: configuration.redirectURI.absoluteString),
            URLQueryItem(name: "response_mode", value: "query"),
            URLQueryItem(name: "scope", value: configuration.scopes.joined(separator: " ")),
            URLQueryItem(name: "state", value: pkce.state),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: pkce.method),
            URLQueryItem(name: "prompt", value: "select_account"),
        ]
        if let hint = loginHint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty {
            queryItems.append(URLQueryItem(name: "login_hint", value: hint))
        }
        components.queryItems = queryItems

        guard let url = components.url else {
            throw EntraOAuthError.invalidConfiguration("Failed to construct Entra authorization URL.")
        }
        return url
    }

    public func parseCallbackURL(_ callbackURL: URL, expectedState: String) throws -> String {
        guard let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false) else {
            throw EntraOAuthError.missingAuthorizationCode
        }
        let items = components.queryItems ?? []
        let query = Dictionary(items.compactMap { item -> (String, String)? in
            guard let value = item.value else { return nil }
            return (item.name, value)
        }, uniquingKeysWith: { _, latest in latest })

        if let errorCode = query["error"], !errorCode.isEmpty {
            throw EntraOAuthError.authorizationDenied(
                code: errorCode,
                description: query["error_description"]
            )
        }

        guard query["state"] == expectedState else {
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
            ("client_id", configuration.clientID.trimmingCharacters(in: .whitespacesAndNewlines)),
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
            ("client_id", configuration.clientID.trimmingCharacters(in: .whitespacesAndNewlines)),
            ("refresh_token", trimmed),
            ("scope", configuration.scopes.joined(separator: " ")),
        ]
        return try await postTokenRequest(parameters: params, configuration: configuration)
    }

    public func fetchVerifiedUserProfile(
        accessToken: String,
        graphBaseURL: URL = EntraOAuthConfiguration.defaultGraphBaseURL
    ) async throws -> VerifiedGraphUser {
        let url = graphBaseURL.appendingPathComponent("me")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await transport.send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw EntraOAuthError.profileLookupFailed(response.statusCode)
        }
        do {
            return try JSONDecoder().decode(VerifiedGraphUser.self, from: data)
        } catch {
            throw EntraOAuthError.profileLookupFailed(response.statusCode)
        }
    }

    public func makeCredentials(
        accountID: AccountID,
        tenantID: TenantID,
        userID: UserID,
        tokenResponse: EntraTokenResponse,
        fallbackRefreshToken: String? = nil,
        fallbackScopes: [String] = []
    ) -> StoredAccountCredentials {
        let expiresAt = tokenResponse.expiresIn.map { now().addingTimeInterval(TimeInterval($0)) }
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

    // MARK: - Private

    private func postTokenRequest(
        parameters: [(String, String)],
        configuration: EntraOAuthConfiguration
    ) async throws -> EntraTokenResponse {
        let tenantID = configuration.tenantID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tenantID.isEmpty else {
            throw EntraOAuthError.invalidConfiguration("Tenant ID is required.")
        }

        var components = URLComponents()
        components.scheme = "https"
        components.host = configuration.authorityHost
        components.path = "/\(tenantID)/oauth2/v2.0/token"
        guard let url = components.url else {
            throw EntraOAuthError.invalidConfiguration("Invalid Entra token endpoint.")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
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
    private let store: any CredentialStore
    private let configuration: EntraOAuthConfiguration
    private let oauthClient: EntraOAuthClient
    private let expirySkewSeconds: TimeInterval
    private let now: @Sendable () -> Date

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
    }

    public func accessToken(for accountID: AccountID) async throws -> String {
        guard let credentials = try store.load(for: accountID) else {
            throw ChatServiceError.unavailable("Sign-in required for this account.")
        }

        let checkDate = now().addingTimeInterval(expirySkewSeconds)
        let trimmedAccess = credentials.accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedAccess.isEmpty && !credentials.isExpired(asOf: checkDate) {
            return trimmedAccess
        }

        guard let refreshToken = credentials.refreshToken?.trimmingCharacters(in: .whitespacesAndNewlines),
              !refreshToken.isEmpty
        else {
            throw ChatServiceError.unavailable("Session token expired — please sign in again.")
        }

        do {
            let response = try await oauthClient.refreshTokens(
                refreshToken: refreshToken,
                configuration: configuration
            )
            let updated = oauthClient.makeCredentials(
                accountID: credentials.accountID,
                tenantID: credentials.tenantID,
                userID: credentials.userID,
                tokenResponse: response,
                fallbackRefreshToken: refreshToken,
                fallbackScopes: credentials.scopes
            )
            try store.save(updated)
            return updated.accessToken
        } catch let error as ChatServiceError {
            throw error
        } catch {
            throw ChatServiceError.unavailable("Session refresh failed — please sign in again (\(error.localizedDescription)).")
        }
    }
}
