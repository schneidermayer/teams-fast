import SwiftUI
import TeamsLiteCore

struct SearchOverlay: View {
    @Bindable var coordinator: AppCoordinator
    var focusedTarget: FocusState<FocusTarget?>.Binding
    let onDismiss: () -> Void

    private enum Filter: String, CaseIterable {
        case all = "All", chats = "Chats", messages = "Messages", mail = "Mail", calendar = "Calendar"
    }

    private struct Result {
        let icon: String
        let title: String
        let detail: String
        let account: String
        var badge: String?
        var date: Date?
        let open: () -> Bool
    }

    @State private var query = ""
    @State private var filter = Filter.all
    @State private var selection = 0

    private var searching: Bool { coordinator.isMessageSearchPresented }

    private var scopes: [MessageSearchScope] {
        if let workspace = coordinator.selectedWorkspace, workspace.activeSection.isChat, workspace.selectedConversation != nil {
            return MessageSearchScope.allCases
        }
        return [.currentWorkspace, .allWorkspaces]
    }

    private var results: [Result] {
        let scope = searching ? coordinator.messageSearchScope : .currentWorkspace
        let kind: Filter = scope == .currentChat ? .messages : (searching ? filter : .chats)
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var chats: [Result] = []
        if kind == .all || kind == .chats {
            chats = coordinator.quickSwitchResults(matching: term, scope: scope).map { chat in
                let unread = chat.unreadCount > 0 ? "\(chat.unreadCount) unread" : nil
                let title = chat.kind == .channel && chat.title.hasPrefix("#") ? String(chat.title.dropFirst()) : chat.title
                return Result(
                    icon: chat.kind.symbolName, title: title, detail: chat.subtitle ?? "",
                    account: chat.accountName, badge: chat.hasDraft ? "Draft" : unread
                ) { coordinator.openDestination(chat.destination) }
            }
        }
        guard !term.isEmpty, kind != .chats else { return chats }

        var matches: [Result] = []
        if kind == .all || kind == .messages {
            matches += coordinator.searchMessages(matching: term, scope: scope).map { item in
                Result(
                    icon: item.isThreadReply ? "arrowshape.turn.up.left" : "bubble.left",
                    title: item.conversationTitle, detail: "\(item.senderName) · \(item.body)",
                    account: item.accountName, date: item.timestamp
                ) { coordinator.openDestination(item.destination) }
            }
        }
        if kind == .all || kind == .mail {
            matches += coordinator.searchMail(matching: term, scope: scope).map { item in
                Result(
                    icon: "envelope", title: item.subject, detail: "\(item.senderName) · \(item.preview)",
                    account: item.accountName, date: item.receivedAt
                ) {
                    coordinator.openMail(
                        accountID: item.accountID, sessionGeneration: item.sessionGeneration,
                        folderID: item.folderID, messageID: item.messageID
                    )
                }
            }
        }
        if kind == .all || kind == .calendar {
            matches += coordinator.searchCalendar(matching: term, scope: scope).map { event, generation in
                let account = event.key.accountID
                let detail = [event.organizerName, event.location].compactMap { $0 }.joined(separator: " · ")
                return Result(
                    icon: "calendar", title: event.subject, detail: detail,
                    account: coordinator.workspaces[account]?.profile.displayName ?? "", date: event.start
                ) {
                    coordinator.openCalendarEvent(accountID: account, sessionGeneration: generation, eventID: event.eventID)
                }
            }
        }
        let now = Date()
        matches.sort { abs(($0.date ?? now).timeIntervalSince(now)) < abs(($1.date ?? now).timeIntervalSince(now)) }
        return chats.prefix(6) + matches + chats.dropFirst(6)
    }

    var body: some View {
        let items = results
        func open(_ index: Int) {
            guard items.indices.contains(index), items[index].open() else { return }
            onDismiss()
            focusedTarget.wrappedValue = coordinator.selectedWorkspace?.activeSection.isChat == true ? .composer : nil
        }

        return ZStack {
            Color.black.opacity(0.22)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(searching ? "Search on this Mac" : "Jump to a chat or channel", text: $query)
                        .textFieldStyle(.plain)
                        .font(.title3)
                        .focused(focusedTarget, equals: searching ? .messageSearch : .quickSwitcher)
                        .onSubmit { open(selection) }
                    if searching {
                        Picker("Scope", selection: $coordinator.messageSearchScope) {
                            ForEach(scopes) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                    Button(action: onDismiss) { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Close (Esc)")
                }
                .padding(14)

                if searching && coordinator.messageSearchScope == .currentChat {
                    Text(coordinator.selectedWorkspace?.selectedConversation?.title ?? "")
                        .font(.callout.weight(.medium)).foregroundStyle(TeamsPalette.brand)
                        .lineLimit(1).padding(.bottom, 10)
                } else if searching {
                    HStack {
                        Picker("Type", selection: $filter) {
                            ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                        Spacer()
                        Text("Local results").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                }

                Divider()

                if items.isEmpty {
                    Text(query.isEmpty ? "Type a name or keyword to search." : "No matches")
                        .foregroundStyle(.secondary)
                        .padding(20)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(items.indices, id: \.self) { index in
                                    Button { open(index) } label: { row(items[index], selected: index == selection) }
                                        .buttonStyle(.plain)
                                        .focusable(false)
                                }
                            }
                            .padding(8)
                        }
                        .frame(maxHeight: 360)
                        .onChange(of: selection) { proxy.scrollTo(selection) }
                    }
                }
            }
            .frame(width: searching ? 640 : 500)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .shadow(color: .black.opacity(0.18), radius: 20, y: 8)
            .padding(.bottom, 80)
        }
        .onChange(of: scopes) {
            if !scopes.contains(coordinator.messageSearchScope) { coordinator.messageSearchScope = .currentWorkspace }
        }
        .onChange(of: query) { selection = 0 }
        .onChange(of: filter) { selection = 0 }
        .onChange(of: coordinator.messageSearchScope) { selection = 0 }
        .onChange(of: items.count) { selection = min(selection, max(0, items.count - 1)) }
        .onExitCommand(perform: onDismiss)
        .onKeyPress(.downArrow) {
            if selection + 1 < items.count { selection += 1 }
            return .handled
        }
        .onKeyPress(.upArrow) {
            selection = max(selection - 1, 0)
            return .handled
        }
    }

    private func row(_ item: Result, selected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.icon).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).fontWeight(.medium)
                if !item.detail.isEmpty { Text(item.detail).font(.callout).opacity(0.8) }
            }
            Spacer(minLength: 0)
            if let badge = item.badge { Text(badge).font(.caption.weight(.medium)) }
            VStack(alignment: .trailing, spacing: 2) {
                if coordinator.messageSearchScope == .allWorkspaces && searching {
                    Text(item.account).fontWeight(.semibold).frame(maxWidth: 145, alignment: .trailing)
                }
                if let date = item.date { Text(date.formatted(date: .abbreviated, time: .shortened)) }
            }
            .font(.caption)
            .fixedSize()
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .foregroundStyle(selected ? .white : Color.primary)
        .background(selected ? TeamsPalette.brand : .clear, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
    }
}
