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
        let isFocused = focusedTarget.wrappedValue == .composer

        VStack(alignment: .leading, spacing: 8) {
            if let errorMessage = workspace.lastErrorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(errorMessage)
                        .font(.caption)
                    Spacer()
                    Button("Dismiss") { workspace.clearError() }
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

                if !workspace.canSend(in: chatID) {
                    Text("Read-only")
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
                    .foregroundStyle(TeamsPalette.brand)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(TeamsPalette.brandTint, in: Capsule())
                }

                Spacer()

                if !pending.isEmpty {
                    HStack(spacing: 4) {
                        ProgressView().controlSize(.mini)
                        Text("Sending…")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            HStack(alignment: .bottom, spacing: 8) {
                TextField(
                    !workspace.canSend(in: chatID)
                        ? "Read-only preview — sending disabled"
                        : (draft.replyingToMessageID == nil ? "Type a message" : "Reply in thread…"),
                    text: draftTextBinding,
                    axis: .vertical
                )
                .textFieldStyle(.plain)
                .lineLimit(1...5)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(TeamsPalette.card, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(isFocused ? TeamsPalette.brand : TeamsPalette.cardBorder, lineWidth: isFocused ? 1.5 : 1)
                )
                .focused(focusedTarget, equals: .composer)
                .disabled(!workspace.canSend(in: chatID))
                .onSubmit(submit)
                .accessibilityLabel("Message composer for \(workspace.profile.displayName)")

                Button(action: submit) {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 13))
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.borderedProminent)
                .tint(TeamsPalette.brand)
                .disabled(draft.isEmpty || !workspace.connectionState.isConnected || !workspace.canSend(in: chatID))
                .accessibilityLabel("Send message as \(workspace.profile.userDisplayName) in \(workspace.profile.displayName)")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(TeamsPalette.canvas)
    }

    private var draftTextBinding: Binding<String> {
        Binding(
            get: { workspace.draft(for: chatID).text },
            set: { workspace.setDraftText($0, for: chatID) }
        )
    }

    private func submit() {
        guard workspace.canSend(in: chatID), workspace.connectionState.isConnected else { return }
        _ = workspace.sendDraft(for: chatID)
    }
}
