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
        VStack(spacing: 4) {
            ForEach(WorkspaceSection.allCases) { section in
                railButton(for: section)
            }

            Spacer()

            Button {
                coordinator.isConnectAccountPresented = true
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)
                    Text("Account")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .frame(width: 58, height: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Connect Work Account (Preview)")
            .accessibilityLabel("Connect work account")
        }
        .padding(.vertical, 8)
        .frame(width: 64)
        .background(TeamsPalette.chrome)
    }

    private func railButton(for section: WorkspaceSection) -> some View {
        let isActive = workspace?.activeSection == section
        let badge = badgeCount(for: section)

        return Button {
            workspace?.activeSection = section
        } label: {
            ZStack(alignment: .leading) {
                if isActive {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(TeamsPalette.brand)
                        .frame(width: 3, height: 28)
                        .padding(.leading, 2)
                }

                VStack(spacing: 3) {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: isActive ? section.filledSymbolName : section.symbolName)
                            .font(.system(size: 17, weight: isActive ? .semibold : .regular))
                            .foregroundStyle(isActive ? TeamsPalette.brand : .secondary)
                            .frame(width: 26, height: 22)

                        CountBadge(count: badge, color: .red).offset(x: 9, y: -4)
                    }

                    Text(section.title)
                        .font(.system(size: 10, weight: isActive ? .semibold : .medium))
                        .foregroundStyle(isActive ? TeamsPalette.brand : .secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isActive ? TeamsPalette.brand.opacity(0.10) : Color.clear)
                        .padding(.horizontal, 5)
                )
            }
            .frame(width: 64, height: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(section.title)\(badge > 0 ? ", \(badge) unread" : "")\(isActive ? ", selected" : "")")
    }

    private func badgeCount(for section: WorkspaceSection) -> Int {
        guard let workspace else { return 0 }
        switch section {
        case .activity:
            return coordinator.alerts.filter { $0.destination.accountID == workspace.accountID }.count
        case .chat:
            return workspace.totalUnreadCount
        case .calendar, .calls:
            return 0
        case .mail:
            return workspace.totalUnreadMailCount
        }
    }
}
