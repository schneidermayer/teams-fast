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
    @State private var showSettings = false
    @State private var displayName = ""
    @State private var loginHint = ""
    @State private var userDisplayName = ""
    @State private var tenantID = ""
    @State private var clientID = ""
    @State private var accessToken = ""
    @State private var includeCalendar = true
    @State private var includeMail = true
    @State private var allowSend = false
    @State private var isAuthenticating = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(nsImage: AppIcon.image(size: 96, paddedForDock: false))
                    .resizable()
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Sign in to Microsoft Teams")
                        .font(.title2.weight(.semibold))
                    Text("Use your work account. Sign in separately for each organization, such as SBB and Zühlke.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                if authMode == .pkce {
                    VStack(alignment: .leading, spacing: 5) {
                        TextField("Work email (optional)", text: $loginHint)
                            .textContentType(.emailAddress)
                            .controlSize(.large)
                        Text("Leave this blank to choose an account with Microsoft.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("Workspace name (e.g. SBB or Zühlke)", text: $displayName)
                    }
                } else {
                    TextField("Workspace label", text: $displayName)
                    TextField("Your display name (optional)", text: $userDisplayName)
                    SecureField("Delegated Graph access token", text: $accessToken)
                }

                DisclosureGroup("Sign-in settings", isExpanded: $showSettings) {
                    signInSettings
                        .padding(.top, 6)
                }

                Divider()

                if usesMicrosoftTeamsClient && authMode == .pkce {
                    Text("Native Teams chat is read-only. Calendar, mail, and sending remain available with a custom Graph registration.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Toggle("Include calendar", isOn: $includeCalendar)
                    Toggle("Include company mail", isOn: $includeMail)
                    Toggle("Allow sending and editing", isOn: $allowSend)
                }
            }
            .textFieldStyle(.roundedBorder)
            .disabled(isAuthenticating)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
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

                Button(authMode == .pkce ? "Sign in with Microsoft Teams" : "Connect") {
                    Task { await connect() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!isFormValid || isAuthenticating)
            }
        }
        .padding(22)
        .frame(width: 490)
        .interactiveDismissDisabled(isAuthenticating)
        .onAppear {
            clientID = Bundle.main.object(forInfoDictionaryKey: "TeamsLiteEntraClientID") as? String
                ?? EntraOAuthConfiguration.microsoftTeamsClientID
            showSettings = false
        }
    }

    private var signInSettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("Method")
                    Picker("Sign-in method", selection: $authMode) {
                        ForEach(AuthMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                GridRow {
                    Text("Tenant")
                    TextField("Tenant ID or domain", text: $tenantID, prompt: Text("Automatic, or enter an ID or domain"))
                        .labelsHidden()
                }
                GridRow {
                    Text("Client ID")
                    TextField("Entra application ID", text: $clientID)
                        .labelsHidden()
                }
            }
            if !hasClientID {
                Text("Enter the Application (client) ID from your Entra desktop registration for teams-lite.")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Redirect URI  \(selectedRedirectURI.absoluteString)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }

    private var usesMicrosoftTeamsClient: Bool {
        clientID.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(EntraOAuthConfiguration.microsoftTeamsClientID) == .orderedSame
    }

    private var selectedRedirectURI: URL {
        usesMicrosoftTeamsClient
            ? EntraOAuthConfiguration.microsoftTeamsRedirectURI
            : EntraOAuthConfiguration.teamsLiteRedirectURI
    }

    private var hasClientID: Bool {
        UUID(uuidString: clientID.trimmingCharacters(in: .whitespacesAndNewlines)) != nil
    }

    private var isFormValid: Bool {
        guard hasClientID else { return false }
        if authMode == .pkce { return true }
        return [displayName, accessToken].allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private func connect() async {
        guard isFormValid, !isAuthenticating else { return }
        errorMessage = nil
        isAuthenticating = true
        defer { isAuthenticating = false }

        let accountID = AccountID.generate()
        let label = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let oauth = EntraOAuthClient()
        let config = EntraOAuthConfiguration(
            clientID: clientID,
            tenantID: tenantID,
            redirectURI: selectedRedirectURI,
            scopes: usesMicrosoftTeamsClient
                ? EntraOAuthConfiguration.teamsScopes(
                    allowSend: allowSend,
                    includeCalendar: includeCalendar,
                    includeMail: includeMail
                )
                : EntraOAuthConfiguration.scopes(
                    allowSend: allowSend,
                    includeCalendar: includeCalendar,
                    includeMail: includeMail
                )
        )
        let palette: [AccountBadgeTone] = [.cobalt, .amber, .plum, .pine]
        let used = Set(coordinator.orderedWorkspaces.map(\.profile.badgeTone))
        let badgeTone = palette.first { !used.contains($0) }
            ?? palette[coordinator.orderedWorkspaces.count % palette.count]

        do {
            let profile: AccountProfile
            let credentials: StoredAccountCredentials
            switch authMode {
            case .pkce:
                let pkce = try PKCEChallenge.generate()
                let url = try oauth.authorizationURL(configuration: config, pkce: pkce, loginHint: loginHint)
                let callback: URL
                if config.redirectURI.scheme?.lowercased() == "https" {
                    callback = try await NativeClientAuthPresenter(redirectURL: config.redirectURI).authenticate(url: url)
                } else {
                    callback = try await WebAuthSessionPresenter().authenticate(
                        url: url,
                        callbackScheme: config.redirectURI.scheme ?? "teamslite"
                    )
                }
                let code = try oauth.parseCallbackURL(callback, expectedState: pkce.state, redirectURI: config.redirectURI)
                let token = try await oauth.exchangeCode(code, pkce: pkce, configuration: config)
                profile = try await oauth.fetchAccountProfile(
                    accountID: accountID,
                    accessToken: token.accessToken,
                    configuration: config,
                    workspaceLabel: label,
                    badgeTone: badgeTone
                )
                credentials = oauth.makeCredentials(
                    accountID: accountID,
                    tenantID: profile.tenantID,
                    userID: profile.userID,
                    tokenResponse: token,
                    fallbackScopes: config.scopes
                )
            case .manualToken:
                let trimmedName = userDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
                profile = AccountProfile(
                    id: accountID,
                    displayName: label,
                    userDisplayName: trimmedName.isEmpty ? label : trimmedName,
                    userID: UserID("user-\(accountID.rawValue)"),
                    tenantID: TenantID(config.tenantID),
                    tenantName: config.tenantID,
                    badgeTone: badgeTone
                )
                credentials = StoredAccountCredentials(
                    accountID: accountID,
                    tenantID: profile.tenantID,
                    userID: profile.userID,
                    accessToken: accessToken.trimmingCharacters(in: .whitespacesAndNewlines),
                    scopes: config.scopes
                )
            }

            let workspace = try coordinator.connectGraphAccount(
                profile: profile,
                configuration: config.graphConfiguration(
                    for: profile,
                    allowSend: allowSend,
                    includeCalendar: includeCalendar,
                    includeMail: includeMail
                ),
                credentials: credentials,
                oauthClient: oauth
            )
            Task { await workspace.loadInitial() }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
