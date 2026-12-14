import SwiftUI
import TeamsLiteCore

struct ConnectWorkAccountSheet: View {
    let coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var displayName: String = ""
    @State private var userDisplayName: String = ""
    @State private var tenantID: String = ""
    @State private var clientID: String = ""
    @State private var accessToken: String = ""
    @State private var allowSend: Bool = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Connect Work Account (Preview)")
                    .font(.title3)
                    .fontWeight(.semibold)
                Text("Requires your own Microsoft Entra desktop app registration and tenant authorization (see docs/INTEGRATION.md). Defaults to read-only Chat.Read access with manual refresh only.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Form {
                TextField("Workspace Label (e.g. Contoso)", text: $displayName)
                TextField("Your Display Name", text: $userDisplayName)
                TextField("Tenant ID (GUID)", text: $tenantID)
                TextField("Entra App Client ID", text: $clientID)
                SecureField("Delegated Graph Access Token", text: $accessToken)
                Toggle("Enable sending messages (ChatMessage.Send)", isOn: $allowSend)
            }
            .formStyle(.grouped)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Connect") {
                    connect()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!isFormValid)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private var isFormValid: Bool {
        !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !tenantID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func connect() {
        let store: any CredentialStore = coordinator.credentialStore ?? KeychainCredentialStore()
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

        do {
            try store.save(credentials)
        } catch {
            errorMessage = error.localizedDescription
            return
        }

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
        let service = GraphChatService(
            profile: profile,
            configuration: config,
            tokenProvider: CredentialStoreTokenProvider(store: store)
        )

        let workspace = coordinator.addAccount(profile: profile, service: service, selectIfFirst: false)
        coordinator.selectAccount(workspace.accountID)
        Task { @MainActor in
            await workspace.loadInitial()
        }
        dismiss()
    }
}
