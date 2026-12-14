import SwiftUI
import TeamsLiteCore

struct ConnectWorkAccountSheet: View {
    enum AuthMode: String, CaseIterable, Identifiable {
        case pkce = "Sign in with Microsoft"
        case manualToken = "Paste Access Token"

        var id: String { rawValue }
    }

    let coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var authMode: AuthMode = .pkce
    @State private var displayName: String = ""
    @State private var userDisplayName: String = ""
    @State private var tenantID: String = "organizations"
    @State private var clientID: String = ""
    @State private var accessToken: String = ""
    @State private var allowSend: Bool = false
    @State private var isAuthenticating: Bool = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Connect Work Account (Preview)")
                    .font(.title3)
                    .fontWeight(.semibold)
                Text("Requires your own Microsoft Entra desktop app registration with redirect URI \(EntraOAuthConfiguration.defaultRedirectURI.absoluteString) and tenant authorization (see docs/INTEGRATION.md). Defaults to read-only Chat.Read access with manual refresh only.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Picker("Authentication Method", selection: $authMode) {
                ForEach(AuthMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Form {
                TextField("Workspace Label (e.g. Contoso)", text: $displayName)
                if authMode == .manualToken {
                    TextField("Your Display Name", text: $userDisplayName)
                }
                TextField("Tenant ID (GUID or \"organizations\")", text: $tenantID)
                TextField("Entra App Client ID", text: $clientID)
                if authMode == .manualToken {
                    SecureField("Delegated Graph Access Token", text: $accessToken)
                }
                Toggle("Enable sending messages (ChatMessage.Send)", isOn: $allowSend)
            }
            .formStyle(.grouped)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if isAuthenticating {
                    ProgressView()
                        .controlSize(.small)
                    Text("Signing in…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isAuthenticating)

                Button(authMode == .pkce ? "Sign in with Microsoft" : "Connect") {
                    if authMode == .pkce {
                        Task { @MainActor in
                            await connectWithPKCE()
                        }
                    } else {
                        connectWithManualToken()
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!isFormValid || isAuthenticating)
            }
        }
        .padding(20)
        .frame(width: 500)
    }

    private var isFormValid: Bool {
        let baseValid =
            !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !tenantID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if authMode == .manualToken {
            return baseValid && !accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return baseValid
    }

    private func connectWithPKCE() async {
        errorMessage = nil
        isAuthenticating = true
        defer { isAuthenticating = false }

        let trimmedLabel = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTenant = tenantID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedClient = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let scopes = EntraOAuthConfiguration.scopes(allowSend: allowSend)
        let oauthConfig = EntraOAuthConfiguration(
            clientID: trimmedClient,
            tenantID: trimmedTenant,
            scopes: scopes
        )
        let oauthClient = EntraOAuthClient()

        do {
            let pkce = try PKCEChallenge.generate()
            let authURL = try oauthClient.authorizationURL(configuration: oauthConfig, pkce: pkce)
            let presenter = WebAuthSessionPresenter()
            let callbackURL = try await presenter.authenticate(
                url: authURL,
                callbackScheme: oauthConfig.redirectURI.scheme ?? "teamslite"
            )
            let code = try oauthClient.parseCallbackURL(callbackURL, expectedState: pkce.state)
            let tokenResponse = try await oauthClient.exchangeCode(code, pkce: pkce, configuration: oauthConfig)
            let verifiedUser = try await oauthClient.fetchVerifiedUserProfile(
                accessToken: tokenResponse.accessToken,
                graphBaseURL: oauthConfig.graphBaseURL
            )

            let accountID = AccountID.generate()
            let userID = UserID(verifiedUser.id)
            let credentials = oauthClient.makeCredentials(
                accountID: accountID,
                tenantID: TenantID(trimmedTenant),
                userID: userID,
                tokenResponse: tokenResponse,
                fallbackScopes: scopes
            )
            let profile = AccountProfile(
                id: accountID,
                displayName: trimmedLabel,
                userDisplayName: verifiedUser.displayName,
                userID: userID,
                tenantID: TenantID(trimmedTenant),
                tenantName: trimmedTenant,
                badgeTone: .amber
            )
            let graphConfig = GraphClientConfiguration(
                clientID: trimmedClient,
                tenantID: trimmedTenant,
                scopes: scopes,
                allowSend: allowSend
            )

            let workspace = try coordinator.connectGraphAccount(
                profile: profile,
                configuration: graphConfig,
                credentials: credentials,
                oauthClient: oauthClient
            )
            Task { @MainActor in
                await workspace.loadInitial()
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func connectWithManualToken() {
        errorMessage = nil
        let accountID = AccountID.generate()
        let trimmedLabel = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUser = userDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTenant = tenantID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedClient = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedToken = accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let scopes = allowSend ? ["Chat.Read", "ChatMessage.Send"] : ["Chat.Read"]

        let credentials = StoredAccountCredentials(
            accountID: accountID,
            tenantID: TenantID(trimmedTenant),
            userID: UserID("user-\(accountID.rawValue)"),
            accessToken: trimmedToken,
            scopes: scopes
        )
        let profile = AccountProfile(
            id: accountID,
            displayName: trimmedLabel,
            userDisplayName: trimmedUser.isEmpty ? trimmedLabel : trimmedUser,
            userID: credentials.userID,
            tenantID: TenantID(trimmedTenant),
            tenantName: trimmedTenant,
            badgeTone: .amber
        )
        let config = GraphClientConfiguration(
            clientID: trimmedClient,
            tenantID: trimmedTenant,
            scopes: scopes,
            allowSend: allowSend
        )

        do {
            let workspace = try coordinator.connectGraphAccount(
                profile: profile,
                configuration: config,
                credentials: credentials
            )
            Task { @MainActor in
                await workspace.loadInitial()
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
