import SwiftUI
import TeamsFastCore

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
    @State private var tenantID = ""
    @State private var clientID = ""
    @State private var accessToken = ""
    @State private var includeCalendar = true
    @State private var includeMail = true
    @State private var includeChannels = true
    @State private var includePresence = false
    @State private var syncReadState = false
    @State private var allowKeepGreen = false
    @State private var allowSend = true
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
                    Text("Sign in separately for each organization.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 9) {
                if authMode == .pkce {
                    VStack(alignment: .leading, spacing: 5) {
                        TextField("Work email (optional)", text: $loginHint)
                            .textContentType(.emailAddress)
                            .controlSize(.large)
                        TextField("Workspace name (optional)", text: $displayName)
                    }
                } else {
                    TextField("Workspace name", text: $displayName)
                    SecureField("Delegated Graph access token", text: $accessToken)
                }

                DisclosureGroup("Sign-in settings", isExpanded: $showSettings) {
                    signInSettings
                        .padding(.top, 6)
                }

                Divider()

                Toggle("Include channels", isOn: $includeChannels)
                if !usesMicrosoftTeamsClient || authMode == .manualToken {
                    Toggle("Show online status", isOn: $includePresence)
                    if allowSend {
                        Toggle("Allow status changes and Keep green", isOn: $allowKeepGreen)
                        Toggle("Sync chats marked as read with Teams", isOn: $syncReadState)
                    }
                }
                Toggle("Include calendar", isOn: $includeCalendar)
                Toggle("Include company mail", isOn: $includeMail)
                Toggle("Allow sending, reactions, and editing", isOn: $allowSend)

                Text("Your organization controls access to Microsoft Graph features.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
            clientID = Bundle.main.object(forInfoDictionaryKey: "TeamsFastEntraClientID") as? String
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
                Text("Enter the Application (client) ID from your Entra desktop registration for teams-fast.")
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
            : EntraOAuthConfiguration.teamsFastRedirectURI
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
            scopes: usesMicrosoftTeamsClient && authMode == .pkce
                ? EntraOAuthConfiguration.microsoftTeamsScopes
                : EntraOAuthConfiguration.scopes(
                    allowSend: allowSend,
                    includeCalendar: includeCalendar,
                    includeMail: includeMail,
                    includeChannels: includeChannels,
                    includePresence: includePresence,
                    syncReadState: syncReadState,
                    allowKeepGreen: allowKeepGreen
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
                profile = try await oauth.fetchAccountProfile(
                    accountID: accountID,
                    accessToken: accessToken.trimmingCharacters(in: .whitespacesAndNewlines),
                    configuration: config,
                    workspaceLabel: label,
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
                    includeMail: includeMail,
                    includeChannels: includeChannels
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

struct PresenceSetup: View {
    let workspace: AccountWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var clientID = Bundle.main.object(forInfoDictionaryKey: "TeamsFastEntraClientID") as? String ?? ""
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Connect online status").font(.title2.bold())
            Text("Sign in as \(workspace.profile.userDisplayName) to show contact availability until you quit teams-fast. Your chat sign-in stays unchanged.")
            TextField("Entra application (client) ID", text: $clientID)
                .textFieldStyle(.roundedBorder)
            Text("Use an approved desktop app with User.Read and Presence.Read.All. Redirect URI: teamslite://auth/callback")
                .foregroundStyle(.secondary).textSelection(.enabled)
            if let failure { Text(failure).foregroundStyle(.orange).textSelection(.enabled) }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Sign in with Microsoft") {
                    busy = true
                    Task {
                        defer { busy = false }
                        do {
                            try await workspace.connectPresence(clientID: clientID.trimmingCharacters(in: .whitespacesAndNewlines)) { url in
                                try await WebAuthSessionPresenter().authenticate(url: url, callbackScheme: "teamslite")
                            }
                            dismiss()
                        } catch { failure = error.localizedDescription }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(clientID.isEmpty)
            }
        }
        .disabled(busy).interactiveDismissDisabled(busy)
        .padding(22).frame(width: 430)
    }
}
