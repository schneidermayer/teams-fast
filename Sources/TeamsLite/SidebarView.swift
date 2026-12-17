import SwiftUI
import TeamsLiteCore

struct SidebarView: View {
    let workspace: AccountWorkspace
    var focusedTarget: FocusState<FocusTarget?>.Binding
    @State private var filter = Filter.recent
    @State private var unreadOnly = false
    @State private var query = ""
    @State private var collapsedTeams = Set<String>()

    private enum Filter: String, CaseIterable {
        case recent = "Recent", direct = "Direct", groups = "Groups", meetings = "Meetings", channels = "Channels"

        func includes(_ chat: Conversation) -> Bool {
            switch self {
            case .recent: chat.kind != .channel
            case .direct: chat.kind == .direct
            case .groups: chat.kind == .group && !chat.isMeeting
            case .meetings: chat.isMeeting
            case .channels: chat.kind == .channel
            }
        }
    }

    private var results: [Conversation] {
        workspace.conversations.filter { chat in
            filter.includes(chat) && (!unreadOnly || chat.unreadCount > 0)
                && (query.isEmpty || chat.title.localizedStandardContains(query)
                    || chat.subtitle?.localizedStandardContains(query) == true
                    || workspace.preview(for: chat)?.localizedStandardContains(query) == true)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Chat").font(.title2.bold())
                Spacer()
                if filter == .channels && workspace.supportsChannels {
                    Button("Refresh channels", systemImage: "arrow.clockwise") {
                        Task { await workspace.loadChannels() }
                    }
                    .labelStyle(.iconOnly).buttonStyle(.plain)
                    .disabled(workspace.isLoadingChannels)
                }
                Toggle("Unread", isOn: $unreadOnly)
                    .toggleStyle(.button).controlSize(.small)
                    .tint(TeamsPalette.brand)
            }
            .padding(12)

            Picker("Conversations", selection: Binding(get: { filter }, set: selectFilter)) {
                ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).controlSize(.small)
            .padding(.horizontal, 8)

            TextField(filter == .channels ? "Filter teams and channels" : "Filter chats", text: $query)
                .textFieldStyle(.roundedBorder).padding(10)

            if workspace.isWorkAccount && !workspace.canLoadPhotos && !workspace.isRefreshing {
                Button("Refresh chats  ⌘R") { Task { await workspace.refresh() } }
                    .padding([.horizontal, .bottom], 10)
            }

            Divider()
            if workspace.isLoadingChannels || workspace.isRefreshing {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 8)
            }
            if filter == .channels, let error = workspace.channelErrorMessage {
                Button("Retry loading channels") { Task { await workspace.loadChannels() } }
                    .help(error).padding(8)
            }

            let chats = results
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if chats.isEmpty && !workspace.isLoadingChannels && !workspace.isRefreshing {
                            Text("No matching conversations").foregroundStyle(.secondary).padding()
                        } else if filter == .channels {
                            teamSections(chats)
                        } else {
                            ForEach(chats.sorted { $0.lastActivityAt > $1.lastActivityAt }, content: row)
                        }
                    }
                    .padding(6)
                }
                .focused(focusedTarget, equals: .sidebar)
                .onChange(of: workspace.selectedChatID, initial: true) {
                    guard let chat = workspace.selectedConversation else { return }
                    if !filter.includes(chat) { filter = chat.kind == .channel ? .channels : .recent }
                    if let team = chat.subtitle { collapsedTeams.remove(team) }
                    reader.scrollTo(chat.id)
                }
            }
        }
        .background(TeamsPalette.sidebar)
        .onChange(of: filter) { query = "" }
    }

    private func selectFilter(_ selection: Filter) {
        filter = selection
        if selection == .channels && workspace.needsChannelRefresh {
            Task { await workspace.loadChannels() }
        }
    }

    private func teamSections(_ chats: [Conversation]) -> some View {
        let teams = Dictionary(grouping: chats) { $0.subtitle ?? "Other channels" }
        return ForEach(teams.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }, id: \.self) { team in
            let expanded = !collapsedTeams.contains(team) || !query.isEmpty
            Button {
                if expanded { collapsedTeams.insert(team) } else { collapsedTeams.remove(team) }
            } label: {
                Label(team, systemImage: expanded ? "chevron.down" : "chevron.right")
                    .font(.callout.bold()).lineLimit(1).padding(7)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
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
                } else {
                    Image(systemName: chat.isMeeting ? "calendar" : chat.kind.symbolName)
                        .foregroundStyle(.secondary).frame(width: 34)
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
            .padding(7)
            .background(selected ? TeamsPalette.card : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
