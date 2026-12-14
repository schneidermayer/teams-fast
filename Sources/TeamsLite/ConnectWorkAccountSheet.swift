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

    @AppStorage("defaultEntraClientID") private var savedClientID: String = ""

    @State private var authMode: AuthMode = .pkce
    @State private var displayName: String = ""
    @State private var loginHint: String = ""
    @State private var userDisplayName: String = ""
    @State private var tenantID: String = "organizations"
    @State private var clientID: String = ""
    @State private var accessToken: String = ""
    @State private var includeCalendar: Bool = true
    @State private var includeMail: Bool = true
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
                if authMode == .pkce {
                    TextField("Work Email (optional login hint)", text: $loginHint)
                } else {
                    TextField("Your Display Name", text: $userDisplayName)
                }
                TextField("Tenant ID (GUID, domain, or \"organizations\")", text: $tenantID)
                TextField("Entra App Client ID", text: $clientID)
                if authMode == .manualToken {
                    SecureField("Delegated Graph Access Token", text: $accessToken)
                }
                Toggle("Include Calendar (Calendars.Read / ReadWrite)", isOn: $includeCalendar)
                Toggle("Include Company Mail (Mail.Read / ReadWrite + Mail.Send)", isOn: $includeMail)
                Toggle("Enable sending & edits (Chat, Calendar, Mail)", isOn: $allowSend)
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
                    Task { await connect() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!isFormValid || isAuthenticating)
            }
        }
        .padding(20)
        .frame(width: 500)
        .onAppear {
            if clientID.isEmpty, !savedClientID.isEmpty {
                clientID = savedClientID
            }
        }
    }

    private var isFormValid: Bool {
        var requiredFields = [displayName, tenantID, clientID]
        if authMode == .manualToken { requiredFields.append(accessToken) }
        return requiredFields.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private func connect() async {
        errorMessage = nil
        isAuthenticating = true
        defer { isAuthenticating = false }

        let accountID = AccountID.generate()
        let label = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let tenant = tenantID.trimmingCharacters(in: .whitespacesAndNewlines)
        let client = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let oauth = EntraOAuthClient()
        let scopes = EntraOAuthConfiguration.scopes(
            allowSend: allowSend,
            includeCalendar: includeCalendar,
            includeMail: includeMail
        )
        let graphConfig = GraphClientConfiguration(clientID: client, tenantID: tenant, scopes: scopes, allowSend: allowSend)

        do {
            let credentials: StoredAccountCredentials
            let name: String
            switch authMode {
            case .pkce:
                let config = EntraOAuthConfiguration(clientID: client, tenantID: tenant, scopes: scopes)
                let pkce = try PKCEChallenge.generate()
                let url = try oauth.authorizationURL(configuration: config, pkce: pkce, loginHint: loginHint)
                let presenter = WebAuthSessionPresenter()
                let callback = try await presenter.authenticate(
                    url: url,
                    callbackScheme: config.redirectURI.scheme ?? "teamslite"
                )
                let code = try oauth.parseCallbackURL(callback, expectedState: pkce.state)
                let token = try await oauth.exchangeCode(code, pkce: pkce, configuration: config)
                let user = try await oauth.fetchVerifiedUserProfile(accessToken: token.accessToken)
                name = user.displayName
                credentials = oauth.makeCredentials(
                    accountID: accountID,
                    tenantID: TenantID(tenant),
                    userID: UserID(user.id),
                    tokenResponse: token,
                    fallbackScopes: scopes
                )
            case .manualToken:
                let trimmedName = userDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
                name = trimmedName.isEmpty ? label : trimmedName
                credentials = StoredAccountCredentials(
                    accountID: accountID,
                    tenantID: TenantID(tenant),
                    userID: UserID("user-\(accountID.rawValue)"),
                    accessToken: accessToken.trimmingCharacters(in: .whitespacesAndNewlines),
                    scopes: scopes
                )
            }

            let palette: [AccountBadgeTone] = [.cobalt, .amber, .plum, .pine]
            let used = Set(coordinator.orderedWorkspaces.map(\.profile.badgeTone))
            let badgeTone = palette.first { !used.contains($0) }
                ?? palette[coordinator.orderedWorkspaces.count % palette.count]

            let profile = AccountProfile(
                id: accountID,
                displayName: label,
                userDisplayName: name,
                userID: credentials.userID,
                tenantID: credentials.tenantID,
                tenantName: tenant,
                badgeTone: badgeTone
            )
            let workspace = try coordinator.connectGraphAccount(
                profile: profile,
                configuration: graphConfig,
                credentials: credentials,
                oauthClient: oauth
            )
            savedClientID = client
            Task { await workspace.loadInitial() }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
