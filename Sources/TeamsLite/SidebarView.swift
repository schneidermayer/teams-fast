import SwiftUI
import TeamsLiteCore

struct SidebarView: View {
    let coordinator: AppCoordinator
    let workspace: AccountWorkspace
    var focusedTarget: FocusState<FocusTarget?>.Binding

    @State private var unreadOnly = false
    @State private var filter: ConversationKind?

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Chat")
                    .font(.system(size: 16, weight: .bold))
                Spacer()
                Toggle("Unread", isOn: $unreadOnly)
                    .toggleStyle(.button)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(TeamsPalette.brand)
                    .accessibilityLabel("Filter unread chats")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            if !coordinator.isDemoAccount(workspace.accountID) {
                Picker("Conversation type", selection: $filter) {
                    Text("All").tag(nil as ConversationKind?)
                    Text("Direct").tag(ConversationKind.direct as ConversationKind?)
                    Text("Groups").tag(ConversationKind.group as ConversationKind?)
                    Text("Channels").tag(ConversationKind.channel as ConversationKind?)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(filter.map { [$0] } ?? ConversationKind.allCases, id: \.self) { kind in
                        let items = workspace.conversations(of: kind).filter { !unreadOnly || $0.unreadCount > 0 }
                        if !items.isEmpty {
                            conversationSection(title: kind.sectionTitle, conversations: items)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 10)
            }
            .focused(focusedTarget, equals: .sidebar)

            if workspace.needsChannelRefresh && !workspace.isRefreshing {
                Button("Refresh chats and channels  ⌘R") {
                    Task { await workspace.refresh() }
                }
                .buttonStyle(.borderless)
                .padding(10)
            } else if workspace.isLoadingChannels {
                ProgressView("Loading channels…")
                    .controlSize(.small)
                    .padding(10)
            } else if let error = workspace.channelErrorMessage {
                Label("Channel discovery failed. Press ⌘R to retry.", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(10)
                    .help(error)
                    .accessibilityHint(error)
            }
        }
        .background(TeamsPalette.sidebar)
    }

    private func conversationSection(title: String, conversations: [Conversation]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.bottom, 3)

            ForEach(conversations) { conversation in
                conversationRow(conversation)
            }
        }
    }

    private func conversationRow(_ conversation: Conversation) -> some View {
        let isSelected = workspace.selectedChatID == conversation.chatID
        let hasDraft = !workspace.draft(for: conversation.chatID).isEmpty
        let lastMessage = workspace.messages(for: conversation.chatID).last
        let preview = conversation.kind == .channel ? conversation.subtitle : lastMessage?.body ?? conversation.subtitle
        let activity = lastMessage?.timestamp ?? conversation.lastActivityAt

        return Button {
            workspace.selectConversation(conversation.chatID)
        } label: {
            HStack(spacing: 9) {
                if conversation.kind == .channel {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isSelected ? TeamsPalette.brand.opacity(0.16) : Color.primary.opacity(0.06))
                        .frame(width: 30, height: 30)
                        .overlay(
                            Image(systemName: "number")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(isSelected ? TeamsPalette.brand : .secondary)
                        )
                } else {
                    AvatarBadgeView(
                        name: conversation.title,
                        size: 30,
                        tint: isSelected ? TeamsPalette.brand : workspace.profile.badgeTone.color,
                        showPresence: conversation.kind == .direct,
                        isOnline: workspace.connectionState.isConnected
                    )
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(conversation.iconPairedTitle)
                            .font(.system(size: 13, weight: conversation.unreadCount > 0 || isSelected ? .semibold : .regular))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if activity != .distantPast && (conversation.kind != .channel || lastMessage != nil) {
                            Text(Self.timeFormatter.string(from: activity))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack(spacing: 5) {
                        if hasDraft {
                            Text("Draft:")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.red)
                        }
                        Text(hasDraft ? workspace.draft(for: conversation.chatID).text : preview ?? "")
                            .font(.system(size: 11.5))
                            .foregroundStyle(conversation.unreadCount > 0 ? .primary : .secondary)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        CountBadge(count: conversation.unreadCount, color: TeamsPalette.brand)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? TeamsPalette.card : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isSelected ? TeamsPalette.cardBorder : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel(for: conversation, hasDraft: hasDraft, isSelected: isSelected))
    }

    private func accessibilityLabel(for conversation: Conversation, hasDraft: Bool, isSelected: Bool) -> String {
        var parts = ["\(conversation.title), \(conversation.kind.accessibleKindLabel)"]
        if conversation.unreadCount > 0 { parts.append("\(conversation.unreadCount) unread") }
        if hasDraft { parts.append("has draft") }
        if isSelected { parts.append("selected") }
        return parts.joined(separator: ", ")
    }
}
