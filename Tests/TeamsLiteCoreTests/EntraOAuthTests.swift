import Foundation
import Testing
@testable import TeamsLiteCore

@Suite("Microsoft Entra OAuth 2.0 + PKCE and Token Refresh")
struct EntraOAuthTests {
    @Test("Custom sign-in requests presence and read sync only when enabled")
    func optionalScopes() {
        let standard = EntraOAuthConfiguration.scopes(allowSend: true)
        #expect(!standard.contains("Chat.ReadWrite"))
        #expect(!standard.contains("Presence.Read.All"))
        #expect(!standard.contains("Presence.ReadWrite"))
        let readOnly = EntraOAuthConfiguration.scopes(
            allowSend: false, includePresence: true, syncReadState: true, allowKeepGreen: true
        )
        #expect(!readOnly.contains("Presence.ReadWrite"))
        #expect(readOnly.contains("Presence.Read.All"))
        #expect(readOnly.contains("Chat.Read"))
        #expect(!readOnly.contains("Chat.ReadWrite"))
        let synced = EntraOAuthConfiguration.scopes(allowSend: true, syncReadState: true, allowKeepGreen: true)
        #expect(synced.contains("Presence.ReadWrite"))
        #expect(synced.contains("Presence.Read"))
        #expect(!synced.contains("Presence.Read.All"))
        #expect(synced.contains("Chat.ReadWrite"))
        #expect(!synced.contains("Chat.Read"))
    }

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

    @Test("Microsoft Teams native sign-in uses Skype resource scopes and token claims without Graph profile lookup")
    func microsoftTeamsDesktopIdentity() async throws {
        let tenantID = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
        let payload = Data(#"{"tid":"aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee","oid":"user-teams","name":"Teams User","upn":"teams@example.test"}"#.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let accessToken = "e30.\(payload).signature"
        #expect(EntraOAuthClient.tenantID(fromAccessToken: accessToken) == tenantID)
        #expect(EntraOAuthClient.nativeTeamsIdentity(fromAccessToken: accessToken)?.userID == "user-teams")
        #expect(EntraOAuthClient.nativeTeamsIdentity(fromAccessToken: "not-a-jwt") == nil)

        let config = EntraOAuthConfiguration()
        #expect(config.clientID == "1fec8e78-bce4-4aaf-ab1b-5451cc387264")
        #expect(config.redirectURI.absoluteString == "https://login.microsoftonline.com/common/oauth2/nativeclient")
        #expect(config.scopes == ["offline_access", "https://api.spaces.skype.com/.default"])
        #expect(!config.scopes.contains { $0.contains("graph.microsoft.com") })

        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            #expect(url.path == "/organizations/oauth2/v2.0/token")
            #expect(request.value(forHTTPHeaderField: "x-client-SKU") == "MSAL.xplat.macOS")
            #expect(request.value(forHTTPHeaderField: "x-client-VER") == "0.20.6")
            #expect(request.value(forHTTPHeaderField: "X-OneAuth-Version") == "11.2.3")
            #expect(request.value(forHTTPHeaderField: "User-Agent") == "OneAuth/11.2.3 (macOS)")
            #expect(request.value(forHTTPHeaderField: "return-client-request-id") == "true")
            #expect(request.value(forHTTPHeaderField: "client-request-id")?.isEmpty == false)
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            #expect(body.contains("scope=offline_access%20https://api.spaces.skype.com/.default"))
            #expect(!body.contains("graph.microsoft.com"))
            #expect(!body.contains("client_secret"))
            return (Data(#"{"access_token":"\#(accessToken)","refresh_token":"renew","expires_in":3600}"#.utf8),
                    HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let client = EntraOAuthClient(transport: transport)
        let pkce = PKCEChallenge(verifier: "verifier", challenge: "challenge", state: "state")
        let authorizationURL = try client.authorizationURL(configuration: config, pkce: pkce)
        let query = URLComponents(url: authorizationURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(query.contains(URLQueryItem(name: "redirect_uri", value: config.redirectURI.absoluteString)))
        #expect(query.contains(URLQueryItem(name: "haschrome", value: "1")))
        #expect(query.contains(URLQueryItem(name: "x-client-SKU", value: "MSAL.xplat.macOS")))
        #expect(query.contains(URLQueryItem(name: "scope", value: "offline_access https://api.spaces.skype.com/.default")))

        let callback = URL(string: "\(config.redirectURI.absoluteString)?code=teams-code&state=state")!
        #expect(try client.parseCallbackURL(callback, expectedState: "state", redirectURI: config.redirectURI) == "teams-code")
        let token = try await client.exchangeCode("teams-code", pkce: pkce, configuration: config)
        let profile = try await client.fetchAccountProfile(
            accountID: .generate(), accessToken: token.accessToken, configuration: config,
            workspaceLabel: "Northwind", badgeTone: .cobalt
        )
        #expect(profile.displayName == "Northwind")
        #expect(profile.userDisplayName == "Teams User")
        #expect(profile.userEmail == "teams@example.test")
        #expect(profile.userID == UserID("user-teams"))
        #expect(profile.tenantID == TenantID(tenantID))
        #expect(transport.recordedRequests().map { $0.url?.path } == ["/organizations/oauth2/v2.0/token"])

        let nativeConfiguration = config.graphConfiguration(for: profile, allowSend: false)
        #expect(nativeConfiguration.usesNativeTeamsChat)
        #expect(!nativeConfiguration.includeCalendar)
        #expect(!nativeConfiguration.includeMail)

        let graphConfiguration = GraphClientConfiguration(
            clientID: "graph", tenantID: "tenant",
            scopes: ["https://graph.microsoft.com/Calendars.Read", "https://graph.microsoft.com/Mail.Read"]
        )
        #expect(graphConfiguration.includeCalendar)
        #expect(graphConfiguration.includeMail)
        let disabledConfiguration = GraphClientConfiguration(
            clientID: "graph", tenantID: "tenant", scopes: ["https://graph.microsoft.com/.default"],
            includeCalendar: false, includeMail: false
        )
        let persisted = try JSONEncoder().encode(disabledConfiguration)
        let restored = try JSONDecoder().decode(GraphClientConfiguration.self, from: persisted)
        #expect(!restored.includeCalendar)
        #expect(!restored.includeMail)

        let legacyRecord = Data(#"{"clientID":"legacy","tenantID":"tenant","scopes":["Calendars.Read"],"allowSend":false,"baseURL":"https://graph.microsoft.com/v1.0"}"#.utf8)
        let legacy = try JSONDecoder().decode(GraphClientConfiguration.self, from: legacyRecord)
        #expect(legacy.includeCalendar)
        #expect(!legacy.includeMail)
        #expect(!legacy.usesNativeTeamsChat)
    }

    @Test("Authorization URL and callback validation enforce state and surface Entra errors")
    func authorizeURLAndCallbackParsing() throws {
        let client = EntraOAuthClient()
        let config = EntraOAuthConfiguration(
            clientID: "11111111-2222-3333-4444-555555555555",
            redirectURI: EntraOAuthConfiguration.teamsLiteRedirectURI,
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
        #expect(query["redirect_uri"] == "teamslite://auth/callback")
        #expect(query["prompt"] == "select_account")
        #expect(query["response_type"] == "code")
        #expect(query["code_challenge"] == "challenge-abc")
        #expect(query["code_challenge_method"] == "S256")
        #expect(query["state"] == "state-xyz")
        #expect(query["client_secret"] == nil)
        #expect(query["scope"] == "offline_access User.Read User.ReadBasic.All Chat.Read")
        #expect(query["login_hint"] == nil)

        let hintedURL = try client.authorizationURL(configuration: config, pkce: pkce, loginHint: "  mina+work@northwind.example ")
        let hintedComponents = try #require(URLComponents(url: hintedURL, resolvingAgainstBaseURL: false))
        #expect(hintedComponents.queryItems?.first(where: { $0.name == "login_hint" })?.value == "mina+work@northwind.example")
        #expect(hintedURL.absoluteString.contains("mina%2Bwork"))
        #expect(hintedComponents.queryItems?.first(where: { $0.name == "prompt" }) == nil)

        let okCallback = URL(string: "teamslite://auth/callback?code=auth-code-99&state=state-xyz")!
        #expect(try client.parseCallbackURL(okCallback, expectedState: "state-xyz", redirectURI: config.redirectURI) == "auth-code-99")

        for invalid in [
            "teamslite://other/callback?code=abc&state=state-xyz",
            "teamslite://auth/other?code=abc&state=state-xyz",
            "teamslite://auth/callback?code=abc&code=def&state=state-xyz",
            "teamslite://auth/callback?code=abc&state=wrong&state=state-xyz",
        ] {
            #expect(throws: EntraOAuthError.invalidCallback) {
                _ = try client.parseCallbackURL(URL(string: invalid)!, expectedState: "state-xyz", redirectURI: config.redirectURI)
            }
        }

        let badState = URL(string: "teamslite://auth/callback?code=auth-code-99&state=tampered")!
        #expect(throws: EntraOAuthError.stateMismatch) {
            _ = try client.parseCallbackURL(badState, expectedState: "state-xyz", redirectURI: config.redirectURI)
        }
        #expect(throws: EntraOAuthError.stateMismatch) {
            _ = try client.parseCallbackURL(URL(string: "teamslite://auth/callback?code=abc")!, expectedState: "state-xyz", redirectURI: config.redirectURI)
        }

        let denied = URL(string: "teamslite://auth/callback?error=access_denied&error_description=User%20cancelled")!
        #expect(throws: EntraOAuthError.authorizationDenied(code: "access_denied", description: "User cancelled")) {
            _ = try client.parseCallbackURL(denied, expectedState: "state-xyz", redirectURI: config.redirectURI)
        }

        let readAll = EntraOAuthConfiguration.scopes(allowSend: false, includeCalendar: true, includeMail: true)
        #expect(readAll == ["offline_access", "User.Read", "User.ReadBasic.All", "Chat.Read", "Calendars.Read", "Mail.Read"])

        let writeAll = EntraOAuthConfiguration.scopes(allowSend: true, includeCalendar: true, includeMail: true)
        #expect(writeAll == ["offline_access", "User.Read", "User.ReadBasic.All", "Chat.Read", "ChatMessage.Send", "Calendars.ReadWrite", "Mail.ReadWrite", "Mail.Send"])
    }

    @Test("Invalid registration or tenant paths stop before the browser or token exchange")
    func invalidEntraSettings() async throws {
        let transport = MockHTTPTransport { _ in throw URLError(.badURL) }
        let client = EntraOAuthClient(transport: transport)
        let pkce = try PKCEChallenge.generate()
        for config in [
            EntraOAuthConfiguration(clientID: "\n "),
            EntraOAuthConfiguration(clientID: "client", tenantID: "https://tenant.example"),
            EntraOAuthConfiguration(clientID: "client", tenantID: "a/../organizations"),
        ] {
            #expect(throws: EntraOAuthError.self) {
                try client.authorizationURL(configuration: config, pkce: pkce)
            }
            await #expect(throws: EntraOAuthError.self) {
                try await client.exchangeCode("code", pkce: pkce, configuration: config)
            }
        }
        #expect(transport.recordedRequests().isEmpty)
    }

    @Test("Work and guest sign-ins retain their own client and resolved tenant through offline restore and refresh",
          arguments: ["  ", "guest.example"])
    @MainActor
    func signInAndRefresh(tenant: String) async throws {
        let isGuest = tenant == "guest.example"
        let clientID = isGuest ? "22222222-2222-3333-4444-555555555555" : "11111111-2222-3333-4444-555555555555"
        let organizationID = isGuest ? "bbbbbbbb-bbbb-cccc-dddd-eeeeeeeeeeee" : "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
        let authority = isGuest ? tenant : "organizations"
        let config = EntraOAuthConfiguration(
            clientID: " \(clientID) ",
            tenantID: tenant,
            redirectURI: EntraOAuthConfiguration.teamsLiteRedirectURI,
            scopes: EntraOAuthConfiguration.scopes(allowSend: false)
        )
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            let json: String
            switch url.path {
            case "/\(authority)/oauth2/v2.0/token":
                let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                #expect(body.contains("client_id=\(clientID)"))
                #expect(body.contains("grant_type=authorization_code"))
                json = #"{"access_token":"initial","refresh_token":"renew","expires_in":0}"#
            case "/v1.0/me":
                #expect(request.cachePolicy == .reloadIgnoringLocalCacheData)
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer initial")
                json = #"{"id":"user-42","displayName":"Mina Patel","userPrincipalName":"mina@home.example"}"#
            case "/v1.0/organization":
                #expect(url.host == "graph.microsoft.com")
                #expect(request.cachePolicy == .reloadIgnoringLocalCacheData)
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer initial")
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                #expect(query == [URLQueryItem(name: "$select", value: "id,displayName")])
                json = #"{"value":[{"id":"\#(organizationID)","displayName":"Northwind Studio"}]}"#
            case "/\(organizationID)/oauth2/v2.0/token":
                let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                #expect(body.contains("client_id=\(clientID)"))
                #expect(body.contains("grant_type=refresh_token"))
                json = #"{"access_token":"rotated","expires_in":3600}"#
            case "/v1.0/me/chats":
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer rotated")
                json = #"{"value":[]}"#
            default:
                Issue.record("Unexpected request to \(url.path)")
                throw URLError(.badURL)
            }
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let client = EntraOAuthClient(transport: transport)
        let pkce = try PKCEChallenge.generate()
        let url = try client.authorizationURL(configuration: config, pkce: pkce, loginHint: " \n")
        #expect(url.path == "/\(authority)/oauth2/v2.0/authorize")
        #expect(url.absoluteString.contains("prompt=select_account"))
        let token = try await client.exchangeCode("code", pkce: pkce, configuration: config)
        let profile = try await client.fetchAccountProfile(
            accountID: .generate(), accessToken: token.accessToken, configuration: config,
            workspaceLabel: isGuest ? " Guest " : " ", badgeTone: .cobalt
        )
        #expect(profile.displayName == (isGuest ? "Guest" : "Mina Patel"))
        #expect(profile.userID == UserID("user-42"))
        #expect(profile.userEmail == "mina@home.example")
        #expect(profile.tenantName == "Northwind Studio")
        #expect(profile.tenantID == TenantID(organizationID))
        let credentials = client.makeCredentials(
            accountID: profile.id, tenantID: profile.tenantID, userID: profile.userID,
            tokenResponse: token, fallbackScopes: config.scopes
        )
        let store = InMemoryCredentialStore()
        let registry = InMemoryAccountRegistryStore()
        let coordinator = AppCoordinator(credentialStore: store, accountRegistry: registry)
        try coordinator.connectGraphAccount(
            profile: profile, configuration: config.graphConfiguration(for: profile, allowSend: false),
            credentials: credentials, transport: transport, oauthClient: client
        )
        let restored = AppCoordinator(credentialStore: store, accountRegistry: registry)
        let workspaces = restored.restorePersistedAccounts(transport: transport, oauthClient: client)
        #expect(transport.recordedRequests().count == 3)
        let workspace = try #require(workspaces.first)
        await workspace.refresh()
        #expect(workspace.connectionState.isConnected)
        #expect(transport.recordedRequests().count == 5)
        #expect(try store.load(for: profile.id)?.tenantID == TenantID(organizationID))
    }

    @Test("An unauthenticated profile cannot create a work account")
    func profileVerificationRequired() async throws {
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            #expect(url.path == "/v1.0/me")
            return (Data(), HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: nil)!)
        }
        let client = EntraOAuthClient(transport: transport)
        await #expect(throws: EntraOAuthError.profileLookupFailed(401)) {
            try await client.fetchAccountProfile(
                accountID: .generate(), accessToken: "invalid", configuration: .init(clientID: "client", scopes: ["User.Read", "Chat.Read"]),
                workspaceLabel: "", badgeTone: .cobalt
            )
        }
        #expect(transport.recordedRequests().count == 1)
    }

    @Test("A missing organization leaves the chosen authority intact, a conflicting GUID is rejected")
    func organizationLookupFallbackAndMismatch() async throws {
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            let (status, json): (Int, String)
            if url.path.hasSuffix("/me") {
                (status, json) = (200, #"{"id":"user-1","displayName":"Mina"}"#)
            } else if request.value(forHTTPHeaderField: "Authorization") == "Bearer denied" {
                (status, json) = (403, "{}")
            } else {
                (status, json) = (200, #"{"value":[{"id":"aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"}]}"#)
            }
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        let client = EntraOAuthClient(transport: transport)
        for tenant in ["organizations", "guest.example"] {
            let config = EntraOAuthConfiguration(clientID: "client", tenantID: tenant, scopes: ["User.Read", "Chat.Read"])
            let profile = try await client.fetchAccountProfile(
                accountID: .generate(), accessToken: "denied", configuration: config, workspaceLabel: "", badgeTone: .pine
            )
            #expect(profile.tenantID == TenantID(tenant))
            #expect(profile.tenantName == (tenant == "organizations" ? "Work or school" : tenant))
        }
        let config = EntraOAuthConfiguration(clientID: "client", tenantID: "11111111-2222-3333-4444-555555555555", scopes: ["User.Read", "Chat.Read"])
        await #expect(throws: EntraOAuthError.self) {
            try await client.fetchAccountProfile(
                accountID: .generate(), accessToken: "other", configuration: config, workspaceLabel: "", badgeTone: .pine
            )
        }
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
