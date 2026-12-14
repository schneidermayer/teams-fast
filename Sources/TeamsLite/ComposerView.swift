import SwiftUI
import TeamsLiteCore

struct ComposerView: View {
    let workspace: AccountWorkspace
    let chatID: ChatID
    var focusedTarget: FocusState<FocusTarget?>.Binding

    var body: some View {
        let draft = workspace.draft(for: chatID)
        let pending = workspace.pendingSends(for: chatID)
        let toneColor = workspace.profile.badgeTone.color

        VStack(alignment: .leading, spacing: 8) {
            if let errorMessage = workspace.lastErrorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.primary)
                    Spacer()
                    Button("Dismiss") {
                        workspace.clearError()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            HStack(spacing: 8) {
                Circle()
                    .fill(toneColor)
                    .frame(width: 7, height: 7)

                Text("Sending as \(workspace.profile.userDisplayName) · \(workspace.profile.displayName)")
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundStyle(.secondary)

                if workspace.isReadOnly {
                    Text("Read-only (Chat.Read)")
                        .font(.caption2)
                        .fontWeight(.medium)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                }

                if let rootID = draft.replyingToMessageID,
                   let parent = workspace.messages(for: chatID).first(where: { $0.messageID == rootID })
                {
                    HStack(spacing: 4) {
                        Image(systemName: "arrowshape.turn.up.left")
                        Text("Replying to \(parent.senderName)")
                            .lineLimit(1)
                        Button {
                            workspace.setReplyingTo(nil, for: chatID)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Cancel thread reply")
                    }
                    .font(.caption)
                    .foregroundStyle(toneColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(toneColor.opacity(0.12), in: Capsule())
                }

                Spacer()

                if !pending.isEmpty {
                    HStack(spacing: 4) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("Sending…")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            HStack(alignment: .bottom, spacing: 8) {
                TextField(
                    workspace.isReadOnly
                        ? "Read-only preview — sending disabled"
                        : (draft.replyingToMessageID == nil ? "Write a message…" : "Reply in thread…"),
                    text: draftTextBinding,
                    axis: .vertical
                )
                .textFieldStyle(.plain)
                .lineLimit(1...5)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                )
                .focused(focusedTarget, equals: .composer)
                .onSubmit {
                    submit()
                }
                .accessibilityLabel("Message composer for \(workspace.profile.displayName)")

                Button {
                    submit()
                } label: {
                    Image(systemName: "paperplane.fill")
                        .font(.body)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.borderedProminent)
                .tint(toneColor)
                .disabled(draft.isEmpty || !workspace.connectionState.isConnected || workspace.isReadOnly)
                .accessibilityLabel("Send message as \(workspace.profile.userDisplayName) in \(workspace.profile.displayName)")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var draftTextBinding: Binding<String> {
        Binding(
            get: { workspace.draft(for: chatID).text },
            set: { workspace.setDraftText($0, for: chatID) }
        )
    }

    private func submit() {
        guard !workspace.isReadOnly else { return }
        _ = workspace.sendDraft(for: chatID)
    }
}
