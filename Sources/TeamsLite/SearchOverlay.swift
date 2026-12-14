import SwiftUI
import TeamsLiteCore

struct SearchOverlay: View {
    @Bindable var coordinator: AppCoordinator
    var focusedTarget: FocusState<FocusTarget?>.Binding
    let onDismiss: () -> Void

    @State private var query = ""
    @State private var highlightedIndex = 0

    private var searchingMessages: Bool { coordinator.isMessageSearchPresented }

    private enum SearchEntry: Identifiable {
        case chat(MessageSearchResult)
        case mail(MailSearchResult)

        var id: String {
            switch self {
            case .chat(let r): return "chat-\(r.id.accountID.rawValue)-\(r.id.chatID.rawValue)-\(r.id.messageID.rawValue)"
            case .mail(let r): return "mail-\(r.id.accountID.rawValue)-\(r.id.messageID.rawValue)"
            }
        }

        var timestamp: Date {
            switch self {
            case .chat(let r): return r.timestamp
            case .mail(let r): return r.receivedAt
            }
        }
    }

    var body: some View {
        if searchingMessages {
            let chatHits = coordinator.searchMessages(matching: query, scope: coordinator.messageSearchScope, limit: 40)
                .map(SearchEntry.chat)
            let mailHits = coordinator.searchMail(matching: query, scope: coordinator.messageSearchScope, limit: 30)
                .map(SearchEntry.mail)
            let combined = (chatHits + mailHits).sorted { $0.timestamp > $1.timestamp }
            panel(combined, onOpen: openSearchEntry, row: searchRow)
        } else {
            panel(coordinator.quickSwitchResults(matching: query), onOpen: openQuickSwitch, row: chatRow)
        }
    }

    private var prompt: String {
        if searchingMessages { return "Search local messages & company mail…" }
        return "Jump to a chat or channel in \(coordinator.selectedWorkspace?.profile.displayName ?? "workspace")…"
    }

    private var emptyText: String {
        if !searchingMessages { return "No matching conversations" }
        return query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Type to search chat messages, email subjects, and senders locally."
            : "No matching messages or emails found."
    }

    private func openQuickSwitch(_ item: QuickSwitchItem) {
        coordinator.openDestination(item.destination)
        finishOpen()
    }

    private func openSearchEntry(_ entry: SearchEntry) {
        switch entry {
        case .chat(let item):
            coordinator.openDestination(item.destination)
        case .mail(let item):
            coordinator.openMail(
                accountID: item.accountID,
                sessionGeneration: item.sessionGeneration,
                folderID: item.folderID,
                messageID: item.messageID
            )
        }
        finishOpen()
    }

    private func finishOpen() {
        coordinator.isQuickSwitcherPresented = false
        coordinator.isMessageSearchPresented = false
        focusedTarget.wrappedValue = .composer
    }

    private func panel<Item: Identifiable, Row: View>(
        _ results: [Item],
        onOpen: @escaping (Item) -> Void,
        row: @escaping (Item, Bool) -> Row
    ) -> some View {
        func open(_ index: Int) {
            guard results.indices.contains(index) else { return }
            onOpen(results[index])
        }

        return ZStack {
            Color.black.opacity(0.22)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField(prompt, text: $query)
                        .textFieldStyle(.plain)
                        .font(.title3)
                        .focused(focusedTarget, equals: searchingMessages ? .messageSearch : .quickSwitcher)
                        .onSubmit { open(highlightedIndex) }

                    if searchingMessages {
                        Picker("Scope", selection: $coordinator.messageSearchScope) {
                            ForEach(MessageSearchScope.allCases) { scope in
                                Text(scope.title).tag(scope)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 220)
                    }

                    Text("ESC")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                Divider()

                if results.isEmpty {
                    Text(emptyText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(searchingMessages ? 20 : 18)
                        .frame(maxWidth: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                                row(item, index == highlightedIndex)
                                    .onTapGesture { open(index) }
                            }
                        }
                        .padding(8)
                    }
                    .frame(maxHeight: searchingMessages ? 340 : 280)
                }
            }
            .frame(width: searchingMessages ? 620 : 480)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.18), radius: 20, y: 8)
            .padding(.bottom, searchingMessages ? 90 : 120)
        }
        .onChange(of: query) { highlightedIndex = 0 }
        .onChange(of: coordinator.messageSearchScope) { highlightedIndex = 0 }
        .onChange(of: results.count) { highlightedIndex = min(highlightedIndex, max(0, results.count - 1)) }
        .onKeyPress(.escape) { onDismiss(); return .handled }
        .onKeyPress(.downArrow) {
            if highlightedIndex + 1 < results.count { highlightedIndex += 1 }
            return .handled
        }
        .onKeyPress(.upArrow) {
            highlightedIndex = max(highlightedIndex - 1, 0)
            return .handled
        }
        .onKeyPress(.return) { open(highlightedIndex); return .handled }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(searchingMessages ? "Local message and mail search" : "Quick switcher")
    }

    private func chatRow(_ item: QuickSwitchItem, isHighlighted: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.kind.symbolName)
                .foregroundStyle(isHighlighted ? .white : .secondary)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.kind == .channel && item.title.hasPrefix("#") ? String(item.title.dropFirst()) : item.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(isHighlighted ? .white : .primary)
                if let subtitle = item.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(isHighlighted ? .white.opacity(0.8) : .secondary)
                }
            }

            Spacer()

            if item.hasDraft {
                Text("Draft")
                    .font(.caption2)
                    .foregroundStyle(isHighlighted ? .white : .secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background((isHighlighted ? Color.white.opacity(0.2) : Color.primary.opacity(0.08)), in: Capsule())
            }

            if item.unreadCount > 0 {
                Text("\(item.unreadCount)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isHighlighted ? TeamsPalette.brand : Color.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(isHighlighted ? Color.white : TeamsPalette.brand, in: Capsule())
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(isHighlighted ? TeamsPalette.brand : Color.clear))
        .contentShape(Rectangle())
        .accessibilityLabel("\(item.title), \(item.kind.accessibleKindLabel) in \(item.accountName)\(item.unreadCount > 0 ? ", \(item.unreadCount) unread" : "")")
    }

    @ViewBuilder
    private func searchRow(_ entry: SearchEntry, isHighlighted: Bool) -> some View {
        switch entry {
        case .chat(let item):
            resultCard(
                accountID: item.destination.accountID,
                accountName: item.accountName,
                kindBadge: item.isThreadReply ? "Thread" : "Chat",
                title: item.conversationTitle,
                senderName: item.senderName,
                body: item.body,
                timestamp: item.timestamp,
                isHighlighted: isHighlighted
            )
        case .mail(let item):
            resultCard(
                accountID: item.accountID,
                accountName: item.accountName,
                kindBadge: "Mail",
                title: item.subject,
                senderName: item.senderName,
                body: item.preview,
                timestamp: item.receivedAt,
                isHighlighted: isHighlighted
            )
        }
    }

    private func resultCard(
        accountID: AccountID,
        accountName: String,
        kindBadge: String,
        title: String,
        senderName: String,
        body: String,
        timestamp: Date,
        isHighlighted: Bool
    ) -> some View {
        let toneColor = coordinator.workspaces[accountID]?.profile.badgeTone.color ?? TeamsPalette.brand

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle()
                    .fill(isHighlighted ? .white : toneColor)
                    .frame(width: 7, height: 7)

                Text(accountName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isHighlighted ? .white : toneColor)

                Text("·")
                    .font(.caption)
                    .foregroundStyle(isHighlighted ? .white.opacity(0.75) : .secondary)

                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(isHighlighted ? .white : .primary)
                    .lineLimit(1)

                Text(kindBadge)
                    .font(.caption2)
                    .foregroundStyle(isHighlighted ? .white : .secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background((isHighlighted ? Color.white.opacity(0.2) : Color.primary.opacity(0.08)), in: Capsule())

                Spacer()

                Text(timestamp.formatted(date: .numeric, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(isHighlighted ? .white.opacity(0.8) : .secondary)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(senderName)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(isHighlighted ? .white : .primary)
                Text(body)
                    .font(.callout)
                    .foregroundStyle(isHighlighted ? .white.opacity(0.9) : .secondary)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(isHighlighted ? TeamsPalette.brand : Color.clear))
        .contentShape(Rectangle())
        .accessibilityLabel("\(accountName), \(title), \(senderName): \(body)")
    }
}
