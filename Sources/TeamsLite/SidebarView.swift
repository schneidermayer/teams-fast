import SwiftUI
import TeamsLiteCore

struct SidebarView: View {
    let coordinator: AppCoordinator
    var focusedTarget: FocusState<FocusTarget?>.Binding
    let onOpenQuickSwitcher: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            accountPickerHeader
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 10)

            quickJumpButton
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

            Divider()

            if let workspace = coordinator.selectedWorkspace {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(ConversationKind.allCases, id: \.self) { kind in
                            let items = workspace.conversations(of: kind)
                            if !items.isEmpty {
                                conversationSection(title: kind.sectionTitle, conversations: items, workspace: workspace)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 12)
                }
                .focused(focusedTarget, equals: .sidebar)
            } else {
                Spacer()
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var accountPickerHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Workspaces")
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            HStack(spacing: 6) {
                ForEach(Array(coordinator.orderedWorkspaces.enumerated()), id: \.element.id) { index, workspace in
                    accountButton(workspace: workspace, shortcutNumber: index + 1)
                }
            }
        }
    }

    private func accountButton(workspace: AccountWorkspace, shortcutNumber: Int) -> some View {
        let isSelected = coordinator.selectedAccountID == workspace.accountID
        let unread = workspace.totalUnreadCount
        let toneColor = workspace.profile.badgeTone.color

        return Button {
            coordinator.selectAccount(workspace.accountID)
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(workspace.connectionState.isConnected ? toneColor : .orange)
                    .frame(width: 8, height: 8)

                VStack(alignment: .leading, spacing: 1) {
                    Text(workspace.profile.displayName)
                        .font(.subheadline)
                        .fontWeight(isSelected ? .semibold : .regular)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Text("⌘\(shortcutNumber)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 2)

                if unread > 0 {
                    Text("\(unread)")
                        .font(.caption2)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(toneColor, in: Capsule())
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? toneColor.opacity(0.14) : Color(nsColor: .textBackgroundColor).opacity(0.6))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? toneColor.opacity(0.55) : Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accountAccessibilityLabel(workspace: workspace, unread: unread, isSelected: isSelected, shortcutNumber: shortcutNumber))
    }

    private var quickJumpButton: some View {
        Button(action: onOpenQuickSwitcher) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Jump to chat or channel…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("⌘K")
                    .font(.caption2)
                    .fontWeight(.medium)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Quick switcher, Command K")
    }

    private func conversationSection(
        title: String,
        conversations: [Conversation],
        workspace: AccountWorkspace
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.bottom, 2)

            ForEach(conversations) { conversation in
                conversationRow(conversation: conversation, workspace: workspace)
            }
        }
    }

    private func conversationRow(
        conversation: Conversation,
        workspace: AccountWorkspace
    ) -> some View {
        let isSelected = workspace.selectedChatID == conversation.chatID
        let hasDraft = !workspace.draft(for: conversation.chatID).isEmpty
        let toneColor = workspace.profile.badgeTone.color

        return Button {
            workspace.selectConversation(conversation.chatID)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: conversation.kind.symbolName)
                    .font(.callout)
                    .foregroundStyle(isSelected ? toneColor : .secondary)
                    .frame(width: 16)

                Text(conversation.iconPairedTitle)
                    .font(.body)
                    .fontWeight(conversation.unreadCount > 0 || isSelected ? .semibold : .regular)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(.primary)

                Spacer(minLength: 4)

                if hasDraft {
                    Text("Draft")
                        .font(.caption2)
                        .fontWeight(.medium)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                }

                if conversation.unreadCount > 0 {
                    Text("\(conversation.unreadCount)")
                        .font(.caption2)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(toneColor, in: Capsule())
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? toneColor.opacity(0.14) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(conversationAccessibilityLabel(conversation: conversation, hasDraft: hasDraft, isSelected: isSelected))
    }

    private func accountAccessibilityLabel(
        workspace: AccountWorkspace,
        unread: Int,
        isSelected: Bool,
        shortcutNumber: Int
    ) -> String {
        var parts = ["\(workspace.profile.displayName) workspace"]
        if !workspace.connectionState.isConnected {
            parts.append("offline")
        }
        if unread > 0 {
            parts.append("\(unread) unread")
        }
        if isSelected {
            parts.append("selected")
        }
        parts.append("Command \(shortcutNumber)")
        return parts.joined(separator: ", ")
    }

    private func conversationAccessibilityLabel(
        conversation: Conversation,
        hasDraft: Bool,
        isSelected: Bool
    ) -> String {
        var parts = ["\(conversation.title), \(conversation.kind.accessibleKindLabel)"]
        if conversation.unreadCount > 0 {
            parts.append("\(conversation.unreadCount) unread")
        }
        if hasDraft {
            parts.append("has draft")
        }
        if isSelected {
            parts.append("selected")
        }
        return parts.joined(separator: ", ")
    }
}
