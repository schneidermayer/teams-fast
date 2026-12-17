import SwiftUI
import TeamsFastCore

struct TeamsTopBarView: View {
    let coordinator: AppCoordinator
    private static let icon = AppIcon.image(size: 48, paddedForDock: false)

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: Self.icon)
                .resizable().frame(width: 24, height: 24)
            Text("teams-fast").fontWeight(.semibold)
            Spacer()

            Button {
                coordinator.messageSearchScope = .currentWorkspace
                coordinator.isMessageSearchPresented = true
            } label: {
                HStack {
                    Image(systemName: "magnifyingglass")
                    Text("Search messages, people, mail and calendar").lineLimit(1)
                    Spacer()
                    Text("⌘E").font(.caption.weight(.medium))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .frame(maxWidth: 480)
                .background(TeamsPalette.card, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(TeamsPalette.cardBorder))
            }
            .help("Search this workspace (⌘E or ⌘F)")
            .keyboardShortcut("e", modifiers: .command)

            Spacer()
            if coordinator.accountOrder.count <= 2 {
                ForEach(coordinator.orderedWorkspaces, id: \.accountID) { workspace in
                    accountButton(workspace).id(ObjectIdentifier(workspace))
                }
            } else if let workspace = coordinator.selectedWorkspace {
                Menu {
                    ForEach(coordinator.orderedWorkspaces, id: \.accountID) { account in
                        Button(account.profile.displayName + " · " + account.profile.userDisplayName) {
                            coordinator.selectAccount(account.accountID)
                        }
                    }
                } label: {
                    accountLabel(workspace).id(ObjectIdentifier(workspace))
                }
                .menuStyle(.borderlessButton).fixedSize()
            }
            if let workspace = coordinator.selectedWorkspace {
                PresenceControl(workspace: workspace)
                    .id(ObjectIdentifier(workspace))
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
        Button { coordinator.selectAccount(workspace.accountID) } label: {
            accountLabel(workspace)
        }
        .accessibilityAddTraits(coordinator.selectedAccountID == workspace.accountID ? .isSelected : [])
    }

    private func accountLabel(_ workspace: AccountWorkspace) -> some View {
        let profile = workspace.profile
        let selected = coordinator.selectedAccountID == workspace.accountID
        let availability = workspace.connectionState.isConnected ? workspace.ownPresence.title : "Disconnected"
        return HStack(spacing: 6) {
            ProfileAvatar(workspace: workspace, userID: profile.userID, name: profile.userDisplayName, size: 24)
            Text(profile.displayName).lineLimit(1).fontWeight(selected ? .semibold : .regular)
                .frame(maxWidth: 130, alignment: .leading).fixedSize(horizontal: true, vertical: false)
            if !selected && workspace.keepGreenEnabled {
                Image(systemName: "leaf.fill").foregroundStyle(TeamsPalette.presenceOnline)
            }
            if !workspace.connectionState.isConnected {
                Image(systemName: "wifi.exclamationmark").foregroundStyle(.orange)
            }
            CountBadge(count: workspace.totalUnreadCount + workspace.totalUnreadMailCount, color: profile.badgeTone.color)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(selected ? TeamsPalette.card : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        .help([profile.userDisplayName, profile.tenantName, availability].joined(separator: " · "))
        .accessibilityValue(availability)
    }
}

private struct PresenceControl: View {
    let workspace: AccountWorkspace
    @State private var showingStatus = false
    @State private var setup = false

    var body: some View {
        let enabled = workspace.keepGreenEnabled
        let error = workspace.statusError ?? workspace.keepGreenError ?? workspace.presenceError
        let status = workspace.ownPresence
        Button {
            showingStatus.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: error != nil ? "exclamationmark.triangle.fill" : enabled ? "leaf.fill" : "leaf")
                    .foregroundStyle(error != nil ? Color.orange : enabled ? TeamsPalette.presenceOnline : Color.secondary)
                Text(status == .unknown ? "Status" : status.title)
                    .font(.callout.weight(enabled ? .semibold : .regular))
            }
            .fixedSize()
            .padding(.horizontal, 7).frame(height: 28)
            .background(enabled ? TeamsPalette.presenceOnline.opacity(0.13) : Color.clear, in: Capsule())
        }
        .help(error ?? "Manage availability in \(workspace.profile.displayName)")
        .accessibilityLabel("Set status")
        .accessibilityValue(status.title)
        .popover(isPresented: $showingStatus, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    let profile = workspace.profile
                    ProfileAvatar(workspace: workspace, userID: profile.userID, name: profile.userDisplayName, size: 36)
                    VStack(alignment: .leading) {
                        Text(profile.userDisplayName).font(.headline)
                        Text(profile.displayName + " · " + workspace.ownPresence.title).foregroundStyle(.secondary)
                    }
                }
                if workspace.canSetStatus {
                    Divider()
                    Text(workspace.isWorkAccount ? "Set Teams status for one hour" : "Set demo status")
                        .font(.callout).foregroundStyle(.secondary)
                    ForEach(UserPresence.selectable, id: \.self) { status in
                        Button {
                            Task { await workspace.setStatus(status) }
                        } label: {
                            HStack {
                                PresenceBadge(status: status, size: 13)
                                Text(status == .offline ? "Appear offline" : status.title)
                                Spacer()
                                if status == workspace.ownPresence { Image(systemName: "checkmark") }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(workspace.isSettingStatus)
                    }
                    HStack {
                        Button("Reset status") { Task { await workspace.setStatus(nil) } }
                            .disabled(workspace.isSettingStatus)
                        if workspace.isSettingStatus { ProgressView().controlSize(.small) }
                    }
                }
                Divider()
                HStack {
                    Toggle("Keep green", isOn: Binding(
                        get: { workspace.keepGreenEnabled },
                        set: { value in Task { await workspace.setKeepGreen(value) } }
                    ))
                    .toggleStyle(.switch).tint(TeamsPalette.presenceOnline)
                    .disabled(workspace.isUpdatingKeepGreen || (!enabled && !workspace.canKeepGreen))
                    if workspace.isUpdatingKeepGreen { ProgressView().controlSize(.small) }
                }
                ForEach([workspace.statusError, workspace.keepGreenError, workspace.presenceError].compactMap { $0 }, id: \.self) { message in
                    Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        .textSelection(.enabled)
                }
                if workspace.presenceError != nil {
                    Button("Connect online status…") {
                        showingStatus = false
                        setup = true
                    }
                }
                Text(explanation)
                    .font(.callout).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(16).frame(width: 290)
        }
        .sheet(isPresented: $setup) { PresenceSetup(workspace: workspace) }
    }

    private var explanation: String {
        if !workspace.connectionState.isConnected { return "Reconnect this account to update your status." }
        if !workspace.isWorkAccount { return "Manual status takes priority over Keep green in this demo." }
        if !workspace.canKeepGreen { return "Reconnect with editing and status changes enabled to set your status or use Keep green." }
        return "Manual status overrides Keep green. Stay signed in to Teams or enable Keep green to appear online."
    }
}

struct TeamsAppRailView: View {
    let coordinator: AppCoordinator
    let workspace: AccountWorkspace?

    var body: some View {
        VStack(spacing: 2) {
            ForEach([WorkspaceSection.activity, .chat, .channels, .calendar, .calls, .mail]) { section in
                let active = workspace?.activeSection
                let selected = section == .chat ? active?.isChat == true && active != .channels : active == section
                item(section.title, icon: section.symbolName, selected: selected, badge: badgeCount(for: section)) {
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
                    .font(.system(size: 19))
                    .frame(height: 21)
                    .overlay(alignment: .topTrailing) {
                        CountBadge(count: badge, color: .red).fixedSize().offset(x: 13, y: -4)
                    }
                Text(title).font(.system(size: 11, weight: selected ? .semibold : .medium))
            }
            .foregroundStyle(selected ? TeamsPalette.brand : .secondary)
            .frame(maxWidth: .infinity, minHeight: 46, maxHeight: 58)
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
        case .chat, .channels:
            return workspace.conversations.reduce(0) { $0 + (section.includes($1) ? $1.unreadCount : 0) }
        default: return 0
        }
    }
}
