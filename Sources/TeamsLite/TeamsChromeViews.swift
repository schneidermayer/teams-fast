import SwiftUI
import TeamsLiteCore

struct TeamsTopBarView: View {
    let coordinator: AppCoordinator

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: AppIcon.image(size: 48, paddedForDock: false))
                .resizable().frame(width: 24, height: 24)
            Text("teams-lite").fontWeight(.semibold)
            Spacer()

            Button {
                coordinator.messageSearchScope = .currentWorkspace
                coordinator.isMessageSearchPresented = true
            } label: {
                HStack {
                    Image(systemName: "magnifyingglass")
                    Text("Search chats, mail, and calendar").lineLimit(1)
                    Spacer()
                    Text("⌘E").font(.caption)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .frame(maxWidth: 440)
                .background(TeamsPalette.card, in: RoundedRectangle(cornerRadius: 6))
            }
            .help("Search this workspace (⌘E or ⌘F)")
            .keyboardShortcut("e", modifiers: .command)

            Spacer()
            ForEach(coordinator.orderedWorkspaces, id: \.accountID) { workspace in
                accountButton(workspace).id(ObjectIdentifier(workspace))
            }
            if let workspace = coordinator.selectedWorkspace {
                Button("Refresh", systemImage: "arrow.clockwise") {
                    Task { await workspace.refresh() }
                }
                .labelStyle(.iconOnly)
                .disabled(workspace.isRefreshing)
                .help("Refresh \(workspace.profile.displayName) (⌘R)")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .frame(height: 46)
        .background(TeamsPalette.chrome)
    }

    private func accountButton(_ workspace: AccountWorkspace) -> some View {
        let selected = coordinator.selectedAccountID == workspace.accountID
        let profile = workspace.profile
        return Button {
            coordinator.selectAccount(workspace.accountID)
        } label: {
            HStack(spacing: 6) {
                ProfileAvatar(workspace: workspace, userID: profile.userID, name: profile.userDisplayName, size: 24)
                Text(profile.displayName).lineLimit(1).fontWeight(selected ? .semibold : .regular)
                if !workspace.connectionState.isConnected {
                    Image(systemName: "wifi.exclamationmark").foregroundStyle(.orange)
                }
                CountBadge(count: workspace.totalUnreadCount + workspace.totalUnreadMailCount, color: profile.badgeTone.color)
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(selected ? TeamsPalette.card : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        }
        .help(profile.userDisplayName + " · " + profile.tenantName)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct TeamsAppRailView: View {
    let coordinator: AppCoordinator
    let workspace: AccountWorkspace?

    var body: some View {
        VStack(spacing: 2) {
            ForEach(WorkspaceSection.allCases) { section in
                if section == .calendar { Divider().padding(.horizontal, 12) }
                item(section.title, icon: section.symbolName,
                     selected: workspace?.activeSection == section, badge: badgeCount(for: section)) {
                    workspace?.showSection(section)
                }
            }
            Spacer(minLength: 2)
            item("Account", icon: "plus.circle") { coordinator.isConnectAccountPresented = true }
                .help("Connect work account")
        }
        .padding(.vertical, 6)
        .frame(width: 72)
        .background(TeamsPalette.chrome)
    }

    private func item(_ title: String, icon: String, selected: Bool = false, badge: Int = 0,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .symbolVariant(selected ? .fill : .none)
                    .font(.system(size: 17))
                    .frame(height: 21)
                    .overlay(alignment: .topTrailing) {
                        CountBadge(count: badge, color: .red).fixedSize().offset(x: 13, y: -4)
                    }
                Text(title).font(.system(size: 10.5, weight: selected ? .semibold : .medium))
            }
            .foregroundStyle(selected ? TeamsPalette.brand : .secondary)
            .frame(maxWidth: .infinity, minHeight: 40, maxHeight: 51)
            .background(selected ? TeamsPalette.brandTint : .clear, in: RoundedRectangle(cornerRadius: 7))
            .padding(.horizontal, 5)
            .overlay(alignment: .leading) {
                if selected { Capsule().fill(TeamsPalette.brand).frame(width: 3, height: 28) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(badge > 0 ? "\(title), \(badge) unread" : title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func badgeCount(for section: WorkspaceSection) -> Int {
        guard let workspace else { return 0 }
        switch section {
        case .activity: return coordinator.alerts.filter { $0.destination.accountID == workspace.accountID }.count
        case .mail: return workspace.totalUnreadMailCount
        case .direct, .groups, .meetings, .channels:
            return workspace.conversations.reduce(0) { $0 + (section.includes($1) ? $1.unreadCount : 0) }
        default: return 0
        }
    }
}
