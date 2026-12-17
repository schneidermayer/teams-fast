import SwiftUI
import TeamsLiteCore

struct CallsView: View {
    let workspace: AccountWorkspace
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Calls").font(.title2.bold())
            HStack {
                TextField("Search chats or enter a work email", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                CallButtons(workspace: workspace, address: query)
            }
            Text("Audio and video calls open in Microsoft Teams. Check your account there before joining.")
                .font(.callout).foregroundStyle(.secondary)
            List {
                ForEach(workspace.conversations.filter(matches)) { chat in
                    HStack(spacing: 12) {
                        ProfileAvatar(workspace: workspace, userID: chat.peerID, name: chat.title, size: 36)
                        VStack(alignment: .leading) {
                            Text(chat.title).fontWeight(.medium)
                            let status = workspace.presence(for: chat)
                            let details = [status == .unknown ? nil : status.title,
                                           chat.kind == .direct ? chat.callRecipients?.first : nil].compactMap { $0 }
                            if !details.isEmpty {
                                Text(details.joined(separator: " · ")).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        CallButtons(workspace: workspace, conversation: chat)
                    }
                    .padding(.vertical, 5)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .padding(24)
        .frame(maxWidth: 780)
        .frame(maxWidth: .infinity)
        .background(TeamsPalette.card)
    }

    private func matches(_ chat: Conversation) -> Bool {
        guard chat.kind != .channel, !chat.isMeeting else { return false }
        return query.isEmpty || chat.title.localizedStandardContains(query)
            || chat.callRecipients?.contains(where: { $0.localizedStandardContains(query) }) == true
    }
}

struct CallButtons: View {
    let workspace: AccountWorkspace
    var conversation: Conversation? = nil
    var address: String = ""
    @State private var resolving = false
    @State private var callURL: URL?
    @State private var prompt: String?
    @State private var recipients = ""

    var body: some View {
        if conversation?.kind != .channel && conversation?.isMeeting != true {
            HStack(spacing: 14) {
                button(video: false)
                button(video: true)
            }
            .buttonStyle(.borderless)
            .disabled(resolving || !workspace.isWorkAccount || (conversation == nil && link([address], video: false) == nil))
            .alert(prompt ?? "", isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } })) {
                if let callURL {
                    Button("Open Teams") {
                        guard !workspace.isSignedOut else { return }
                        NSWorkspace.shared.open(callURL)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(recipients)
            }
        }
    }

    private func button(video: Bool) -> some View {
        let label = video ? "Video call" : "Audio call"
        return Button {
            resolving = true
            Task {
                defer { resolving = false }
                let users: [String]
                if let conversation {
                    users = (try? await workspace.callRecipients(for: conversation.chatID)) ?? []
                } else {
                    users = [address]
                }
                guard !workspace.isSignedOut else { return }
                callURL = link(users, video: video)
                prompt = callURL == nil ? "No Teams address available" : "\(label) · \(workspace.profile.displayName)"
                recipients = callURL == nil ? "Enter the person's work email in Calls." : users.joined(separator: ", ")
            }
        } label: {
            Image(systemName: video ? "video" : "phone").font(.title3)
        }
        .help(workspace.isWorkAccount ? label : "Calls require a connected work account")
        .accessibilityLabel(label)
    }

    private func link(_ users: [String], video: Bool) -> URL? {
        TeamsCall.link(to: users, video: video, tenant: workspace.profile.tenantID)
    }
}
