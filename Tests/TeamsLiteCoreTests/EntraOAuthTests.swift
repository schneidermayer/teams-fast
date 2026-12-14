import Foundation
import Testing
@testable import TeamsLiteCore

@Suite("Microsoft Entra OAuth 2.0 + PKCE and Token Refresh")
struct EntraOAuthTests {
    @Test("PKCE verifier and S256 challenge match RFC 7636 Appendix B test vector")
    func pkceChallengeMatchesRFC7636() throws {
        let rfcVerifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        let expectedChallenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        #expect(PKCEChallenge.challenge(forVerifier: rfcVerifier) == expectedChallenge)

        let generated = try PKCEChallenge.generate()
        #expect(generated.method == "S256")
        #expect(generated.verifier.count == 43)
        #expect(!generated.verifier.contains("+"))
        #expect(!generated.verifier.contains("/"))
        #expect(!generated.verifier.contains("="))
        #expect(PKCEChallenge.challenge(forVerifier: generated.verifier) == generated.challenge)
        #expect(!generated.state.isEmpty)
    }

    @Test("Authorization URL and callback validation enforce state and surface Entra errors")
    func authorizeURLAndCallbackParsing() throws {
        let client = EntraOAuthClient()
        let config = EntraOAuthConfiguration(
            clientID: "11111111-2222-3333-4444-555555555555",
            tenantID: "organizations",
            scopes: EntraOAuthConfiguration.scopes(allowSend: false)
        )
        let pkce = PKCEChallenge(verifier: "verifier-123", challenge: "challenge-abc", state: "state-xyz")

        let authURL = try client.authorizationURL(configuration: config, pkce: pkce)
        let components = try #require(URLComponents(url: authURL, resolvingAgainstBaseURL: false))
        #expect(components.scheme == "https")
        #expect(components.host == "login.microsoftonline.com")
        #expect(components.path == "/organizations/oauth2/v2.0/authorize")

        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item in
            item.value.map { (item.name, $0) }
        })
        #expect(query["client_id"] == config.clientID)
        #expect(query["response_type"] == "code")
        #expect(query["code_challenge"] == "challenge-abc")
        #expect(query["code_challenge_method"] == "S256")
        #expect(query["state"] == "state-xyz")
        #expect(query["client_secret"] == nil)
        #expect(query["scope"] == "offline_access User.Read Chat.Read")
        #expect(query["login_hint"] == nil)

        let hintedURL = try client.authorizationURL(configuration: config, pkce: pkce, loginHint: "mina@northwind.example")
        let hintedComponents = try #require(URLComponents(url: hintedURL, resolvingAgainstBaseURL: false))
        #expect(hintedComponents.queryItems?.first(where: { $0.name == "login_hint" })?.value == "mina@northwind.example")

        let okCallback = URL(string: "teamslite://auth/callback?code=auth-code-99&state=state-xyz")!
        #expect(try client.parseCallbackURL(okCallback, expectedState: "state-xyz") == "auth-code-99")

        let badState = URL(string: "teamslite://auth/callback?code=auth-code-99&state=tampered")!
        #expect(throws: EntraOAuthError.stateMismatch) {
            _ = try client.parseCallbackURL(badState, expectedState: "state-xyz")
        }

        let denied = URL(string: "teamslite://auth/callback?error=access_denied&error_description=User%20cancelled")!
        #expect(throws: EntraOAuthError.authorizationDenied(code: "access_denied", description: "User cancelled")) {
            _ = try client.parseCallbackURL(denied, expectedState: "state-xyz")
        }

        let readAll = EntraOAuthConfiguration.scopes(allowSend: false, includeCalendar: true, includeMail: true)
        #expect(readAll == ["offline_access", "User.Read", "Chat.Read", "Calendars.Read", "Mail.Read"])

        let writeAll = EntraOAuthConfiguration.scopes(allowSend: true, includeCalendar: true, includeMail: true)
        #expect(writeAll == ["offline_access", "User.Read", "Chat.Read", "ChatMessage.Send", "Calendars.ReadWrite", "Mail.ReadWrite", "Mail.Send"])
    }

    @Test("Code exchange posts form-urlencoded PKCE verifier and /me verifies Microsoft user identity")
    func codeExchangeAndVerifiedProfileLookup() async throws {
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            if url.path.hasSuffix("/oauth2/v2.0/token") {
                #expect(request.httpMethod == "POST")
                #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
                let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
                #expect(body.contains("grant_type=authorization_code"))
                #expect(body.contains("code_verifier=pkce-verifier-1"))
                #expect(body.contains("code=code-42"))
                #expect(!body.contains("client_secret"))

                let json = """
                {
                  "access_token": "eyJ-access-1",
                  "refresh_token": "0.AR-refresh-1",
                  "expires_in": 3600,
                  "scope": "User.Read Chat.Read",
                  "token_type": "Bearer"
                }
                """
                return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            } else {
                #expect(url.path.hasSuffix("/me"))
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer eyJ-access-1")
                let json = """
                {
                  "id": "entra-user-guid-7",
                  "displayName": "Mina Patel",
                  "userPrincipalName": "mina@northwind.example"
                }
                """
                return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        }

        let anchor = DemoFixtures.baseDate
        let client = EntraOAuthClient(transport: transport, now: { anchor })
        let config = EntraOAuthConfiguration(clientID: "client-abc", tenantID: "tenant-1")
        let pkce = PKCEChallenge(verifier: "pkce-verifier-1", challenge: "unused", state: "s1")

        let token = try await client.exchangeCode("code-42", pkce: pkce, configuration: config)
        #expect(token.accessToken == "eyJ-access-1")
        #expect(token.refreshToken == "0.AR-refresh-1")

        let user = try await client.fetchVerifiedUserProfile(accessToken: token.accessToken)
        #expect(user.id == "entra-user-guid-7")
        #expect(user.displayName == "Mina Patel")

        let creds = client.makeCredentials(
            accountID: AccountID("acct-live-1"),
            tenantID: TenantID("tenant-1"),
            userID: UserID(user.id),
            tokenResponse: token
        )
        #expect(creds.expiresAt == anchor.addingTimeInterval(3600))
        #expect(creds.scopes == ["User.Read", "Chat.Read"])
    }

    @Test("RefreshingGraphTokenProvider reuses fresh tokens, auto-refreshes near expiry, and persists rotated tokens")
    func refreshingTokenProviderLifecycle() async throws {
        let store = InMemoryCredentialStore()
        let accountID = AccountID("acct-refresh-1")
        let baseNow = DemoFixtures.baseDate

        try store.save(StoredAccountCredentials(
            accountID: accountID,
            tenantID: TenantID("tenant-r"),
            userID: UserID("user-r"),
            accessToken: "fresh-token-1",
            refreshToken: "refresh-token-1",
            expiresAt: baseNow.addingTimeInterval(1800),
            scopes: ["offline_access", "Chat.Read"]
        ))

        let transport = MockHTTPTransport { request in
            let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
            #expect(body.contains("grant_type=refresh_token"))
            #expect(body.contains("refresh_token=refresh-token-1"))
            let json = """
            {
              "access_token": "refreshed-token-2",
              "refresh_token": "refresh-token-2",
              "expires_in": 3600,
              "scope": "offline_access Chat.Read"
            }
            """
            return (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }

        let config = EntraOAuthConfiguration(clientID: "client-r", tenantID: "tenant-r")

        let freshClient = EntraOAuthClient(transport: transport, now: { baseNow })
        let freshProvider = RefreshingGraphTokenProvider(
            store: store,
            configuration: config,
            oauthClient: freshClient,
            expirySkewSeconds: 60,
            now: { baseNow }
        )
        let firstToken = try await freshProvider.accessToken(for: accountID)
        #expect(firstToken == "fresh-token-1")
        #expect(transport.recordedRequests().isEmpty)

        let nearExpiry = baseNow.addingTimeInterval(1770)
        let expiringClient = EntraOAuthClient(transport: transport, now: { nearExpiry })
        let expiringProvider = RefreshingGraphTokenProvider(
            store: store,
            configuration: config,
            oauthClient: expiringClient,
            expirySkewSeconds: 60,
            now: { nearExpiry }
        )
        let refreshed = try await expiringProvider.accessToken(for: accountID)
        #expect(refreshed == "refreshed-token-2")
        #expect(transport.recordedRequests().count == 1)

        let persisted = try #require(try store.load(for: accountID))
        #expect(persisted.accessToken == "refreshed-token-2")
        #expect(persisted.refreshToken == "refresh-token-2")

        let noRefreshAccount = AccountID("acct-no-refresh")
        try store.save(StoredAccountCredentials(
            accountID: noRefreshAccount,
            tenantID: TenantID("tenant-r"),
            userID: UserID("user-nr"),
            accessToken: "expired-tok",
            refreshToken: nil,
            expiresAt: baseNow.addingTimeInterval(-10)
        ))
        await #expect(throws: ChatServiceError.self) {
            _ = try await freshProvider.accessToken(for: noRefreshAccount)
        }
    }
}
