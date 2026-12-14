import SwiftUI
import TeamsLiteCore

struct TeamsTopBarView: View {
    let coordinator: AppCoordinator
    let onOpenQuickSwitcher: () -> Void
    let onOpenSearch: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(TeamsPalette.brand)
                    .frame(width: 24, height: 24)
                    .overlay(
                        Text("T")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                    )
                Text("teams-lite")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
            }
            .frame(minWidth: 112, alignment: .leading)

            Spacer(minLength: 8)

            // Signature Teams centered search / command bar
            HStack(spacing: 0) {
                Button(action: onOpenSearch) {
                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text("Search messages, mail, or jump…")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                    }
                    .padding(.leading, 10)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Search local messages and mail, Command F")

                Button(action: onOpenQuickSwitcher) {
                    Text("⌘K")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.trailing, 8)
                .accessibilityLabel("Quick switcher, Command K")
            }
            .frame(maxWidth: 420)
            .background(TeamsPalette.card, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(TeamsPalette.cardBorder, lineWidth: 1)
            )

            Spacer(minLength: 8)

            // Account switcher pills
            HStack(spacing: 6) {
                ForEach(Array(coordinator.orderedWorkspaces.enumerated()), id: \.element.id) { index, workspace in
                    accountPill(workspace: workspace, shortcutNumber: index + 1)
                }
            }

            if let workspace = coordinator.selectedWorkspace {
                Button {
                    Task { @MainActor in await workspace.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Refresh \(workspace.profile.displayName) (⌘R)")
                .accessibilityLabel("Refresh \(workspace.profile.displayName)")

                if coordinator.isDemoAccount(workspace.accountID) {
                    Menu {
                        Button("Inject Message in Other Account") {
                            Task { @MainActor in await coordinator.injectDemoMessageIntoOtherAccount() }
                        }
                        Button("Fail Next Send Once") {
                            Task { @MainActor in await coordinator.failNextSendOnceInSelectedAccount() }
                        }
                        Button(workspace.connectionState.isConnected ? "Simulate \(workspace.profile.displayName) Offline" : "Reconnect \(workspace.profile.displayName)") {
                            Task { @MainActor in await coordinator.toggleAvailability(for: workspace.accountID) }
                        }
                    } label: {
                        Image(systemName: "sparkles")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Demo actions")
                    .accessibilityLabel("Demo actions")
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(TeamsPalette.chrome)
    }

    private func accountPill(workspace: AccountWorkspace, shortcutNumber: Int) -> some View {
        let isSelected = coordinator.selectedAccountID == workspace.accountID
        let tone = workspace.profile.badgeTone.color
        let badgeCount = workspace.totalUnreadCount + workspace.totalUnreadMailCount

        return Button {
            coordinator.selectAccount(workspace.accountID)
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(workspace.connectionState.isConnected ? tone : .orange)
                    .frame(width: 7, height: 7)
                Text(workspace.profile.displayName)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
                Text("⌘\(shortcutNumber)")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                CountBadge(count: badgeCount, color: tone)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? TeamsPalette.card : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isSelected ? tone.opacity(0.6) : TeamsPalette.cardBorder, lineWidth: isSelected ? 1.2 : 0.8)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(workspace.profile.displayName) workspace\(workspace.connectionState.isConnected ? "" : ", offline")\(badgeCount > 0 ? ", \(badgeCount) unread" : "")\(isSelected ? ", selected" : ""), Command \(shortcutNumber)")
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

                        if badge > 0 {
                            Text(badge > 99 ? "99+" : "\(badge)")
                                .font(.system(size: 9, weight: .bold))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Color.red, in: Capsule())
                                .offset(x: 9, y: -4)
                        }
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
            let alertsForAccount = coordinator.alerts.filter { $0.destination.accountID == workspace.accountID }.count
            return alertsForAccount + workspace.totalUnreadCount
        case .chat:
            return workspace.totalUnreadCount
        case .calendar:
            return 0
        case .mail:
            return workspace.totalUnreadMailCount
        }
    }
}
