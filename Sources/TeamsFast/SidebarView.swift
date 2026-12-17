import SwiftUI
import TeamsFastCore

struct SidebarView: View {
    let workspace: AccountWorkspace
    var focusedTarget: FocusState<FocusTarget?>.Binding
    @State private var unreadOnly = false
    @State private var draftsOnly = false
    @State private var favoritesExpanded = true
    @State private var chatsExpanded = true
    @State private var query = ""
    @State private var collapsedTeams = Set<String>()

    private var results: [Conversation] {
        workspace.conversations.filter { chat in
            workspace.activeSection.includes(chat) && (!unreadOnly || chat.unreadCount > 0)
                && (!draftsOnly || !workspace.draft(for: chat.chatID).isEmpty)
                && (query.isEmpty || chat.title.localizedStandardContains(query)
                    || chat.subtitle?.localizedStandardContains(query) == true
                    || workspace.participantNames(in: chat).contains { $0.localizedStandardContains(query) }
                    || workspace.preview(for: chat)?.localizedStandardContains(query) == true)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let channels = workspace.activeSection == .channels
            HStack(spacing: 10) {
                Text(channels ? "Channels" : "Chat").font(.system(size: 19, weight: .bold))
                Spacer()
                if channels && workspace.supportsChannels {
                    Button("Refresh channels", systemImage: "arrow.clockwise") {
                        Task { await workspace.loadChannels() }
                    }
                    .labelStyle(.iconOnly)
                    .disabled(workspace.isLoadingChannels)
                    .help("Refresh teams and channels")
                }
                Button("Read all", systemImage: "checkmark.circle") {
                    workspace.markAllRead()
                }
                .foregroundStyle(TeamsPalette.brand)
                .disabled(!workspace.hasUnreadConversations)
                .help("Mark all chats and channels in \(workspace.profile.displayName) as read")
            }
            .buttonStyle(.plain)
            .frame(height: 56)
            .padding(.horizontal, 16)

            HStack(spacing: 5) {
                filterButton("Unread", selected: unreadOnly) { unreadOnly.toggle() }
                if !channels {
                    ForEach([WorkspaceSection.direct, .groups, .meetings]) { section in
                        let active = workspace.activeSection == section
                        filterButton(section.title, selected: active) { workspace.showSection(active ? .chat : section) }
                    }
                }
            }
            .padding(.horizontal, 12)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(channels ? "Filter teams and channels" : "Filter chats", text: $query)
                    .textFieldStyle(.plain)
                if !query.isEmpty {
                    Button("Clear filter", systemImage: "xmark.circle.fill") { query = "" }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(TeamsPalette.card, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(TeamsPalette.cardBorder))
            .padding(12)

            if workspace.isWorkAccount && !workspace.canLoadPhotos && !workspace.isRefreshing {
                Button("Refresh chats  ⌘R") { Task { await workspace.refresh() } }
                    .padding([.horizontal, .bottom], 10)
            }

            Divider()
            if workspace.isLoadingChannels || workspace.isRefreshing {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 8)
            }
            if workspace.activeSection == .channels, let error = workspace.channelErrorMessage {
                Button("Retry loading channels") { Task { await workspace.loadChannels() } }
                    .help(error).padding(8)
            }

            if !channels {
                Button {
                    draftsOnly.toggle()
                } label: {
                    Label("Drafts", systemImage: "square.and.pencil")
                        .foregroundStyle(draftsOnly ? TeamsPalette.brand : Color.secondary)
                        .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        .background(draftsOnly ? TeamsPalette.brandTint : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 6)
                .accessibilityAddTraits(draftsOnly ? .isSelected : [])
            }
            let chats = results
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if chats.isEmpty && !workspace.isLoadingChannels && !workspace.isRefreshing {
                            Text(unreadOnly && query.isEmpty ? "No unread conversations" : "No matching conversations")
                                .foregroundStyle(.secondary).padding()
                        } else if workspace.activeSection == .channels {
                            teamSections(chats)
                        } else {
                            let favorites = workspace.favoriteChatIDs
                            let ordered = chats.sorted { $0.lastActivityAt > $1.lastActivityAt }
                            chatSection("Favorites", ordered.filter { favorites.contains($0.chatID) }, $favoritesExpanded)
                            chatSection("Chats", ordered.filter { !favorites.contains($0.chatID) }, $chatsExpanded)
                        }
                    }
                    .padding(6)
                }
                .focused(focusedTarget, equals: .sidebar)
                .onChange(of: workspace.selectedChatID, initial: true) {
                    guard let chat = workspace.selectedConversation else { return }
                    if chat.kind == .channel { collapsedTeams.remove(chat.teamKey) }
                    else if workspace.favoriteChatIDs.contains(chat.chatID) { favoritesExpanded = true }
                    else { chatsExpanded = true }
                    reader.scrollTo(chat.id)
                }
            }
        }
        .background(TeamsPalette.sidebar)
        .onChange(of: workspace.activeSection == .channels) {
            query = ""
            draftsOnly = false
            unreadOnly = false
        }
    }

    @ViewBuilder
    private func chatSection(_ title: String, _ chats: [Conversation], _ expanded: Binding<Bool>) -> some View {
        if !chats.isEmpty {
            let visible = expanded.wrappedValue || !query.isEmpty || draftsOnly || unreadOnly
            Button { expanded.wrappedValue.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: visible ? "chevron.down" : "chevron.right").font(.caption2)
                    Text(title).font(.callout)
                }
                .foregroundStyle(.secondary)
                .padding(7).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!query.isEmpty || draftsOnly || unreadOnly)
            if visible { ForEach(chats, content: row) }
        }
    }

    private func filterButton(_ text: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(text, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: selected ? .semibold : .regular))
            .foregroundStyle(selected ? TeamsPalette.brand : Color.primary)
            .padding(.horizontal, 8).frame(height: 25)
            .background(selected ? TeamsPalette.brandTint : TeamsPalette.card, in: Capsule())
            .overlay(Capsule().strokeBorder(selected ? TeamsPalette.brand : TeamsPalette.cardBorder))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func teamSections(_ chats: [Conversation]) -> some View {
        let teams = Dictionary(grouping: chats, by: \.teamKey)
        let sorted = teams.values.compactMap(\.first).sorted {
            ($0.subtitle ?? "Other channels").localizedStandardCompare($1.subtitle ?? "Other channels") == .orderedAscending
        }
        return ForEach(sorted, id: \.teamKey) { channel in
            let team = channel.teamKey
            let expanded = !collapsedTeams.contains(team) || !query.isEmpty
            Button {
                if expanded { collapsedTeams.insert(team) } else { collapsedTeams.remove(team) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption.bold()).frame(width: 13)
                    if !expanded { ChannelPicture(workspace: workspace, channel: channel, size: 22) }
                    Text(channel.subtitle ?? "Other channels").font(.callout.bold()).lineLimit(1)
                }
                .padding(7).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded {
                ForEach(teams[team, default: []].sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }, content: row)
            }
        }
    }

    private func row(_ chat: Conversation) -> some View {
        let selected = workspace.selectedChatID == chat.chatID
        let draft = workspace.draft(for: chat.chatID)
        let last = workspace.messages(for: chat.chatID).last
        let date = max(last?.timestamp ?? .distantPast, chat.lastActivityAt)
        let preview = workspace.preview(for: chat)

        return Button {
            workspace.selectConversation(chat.chatID)
        } label: {
            HStack(spacing: 9) {
                if chat.kind == .direct {
                    ProfileAvatar(workspace: workspace, userID: chat.peerID, name: chat.title, size: 34)
                } else if chat.kind == .channel {
                    ChannelPicture(workspace: workspace, channel: chat, size: 26).frame(width: 34)
                } else {
                    Image(systemName: chat.isMeeting ? "video" : chat.kind.symbolName)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(TeamsPalette.brand).frame(width: 34, height: 34)
                        .background(TeamsPalette.brandTint, in: Circle())
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Text(chat.iconPairedTitle).fontWeight(chat.unreadCount > 0 || selected ? .semibold : .regular)
                        Spacer(minLength: 0)
                        if date != .distantPast && (chat.kind != .channel || last != nil) {
                            Text(Calendar.current.isDateInToday(date)
                                 ? date.formatted(date: .omitted, time: .shortened)
                                 : date.formatted(.dateTime.day().month(.abbreviated)))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if !draft.isEmpty {
                        Text("Draft: " + draft.text).foregroundStyle(.red).font(.callout)
                    } else if let preview, !preview.isEmpty {
                        Text(preview).foregroundStyle(.secondary).font(.callout)
                    }
                }
                CountBadge(count: chat.unreadCount, color: TeamsPalette.brand)
            }
            .lineLimit(1)
            .padding(.vertical, 8).padding(.horizontal, 10)
            .background(selected ? TeamsPalette.card : Color.clear, in: RoundedRectangle(cornerRadius: 7))
            .overlay(alignment: .leading) {
                if selected { Capsule().fill(TeamsPalette.brand).frame(width: 3, height: 24) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(chat.kind == .direct ? workspace.presence(for: chat).title : "")
        .contextMenu {
            if chat.kind != .channel {
                let favorite = workspace.favoriteChatIDs.contains(chat.chatID)
                Button(favorite ? "Remove from Favorites" : "Add to Favorites", systemImage: favorite ? "star.slash" : "star") {
                    workspace.toggleFavorite(chat.key)
                    if favorite { chatsExpanded = true } else { favoritesExpanded = true }
                }
            }
            Button("Mark as read", systemImage: "checkmark.circle") {
                workspace.markConversationRead(chat.chatID)
            }
            .disabled(chat.unreadCount == 0 && workspace.unseenBelowCount(for: chat.chatID) == 0)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private extension Conversation {
    var teamKey: String { teamID ?? subtitle ?? "Other channels" }
}
