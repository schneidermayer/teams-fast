import SwiftUI
import TeamsLiteCore

struct MainWindowView: View {
    @Bindable var coordinator: AppCoordinator

    @FocusState private var focusedTarget: FocusTarget?
    @State private var previousFocusTarget: FocusTarget = .composer

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                TeamsTopBarView(coordinator: coordinator)

                Divider()

                HStack(spacing: 0) {
                    TeamsAppRailView(
                        coordinator: coordinator,
                        workspace: coordinator.selectedWorkspace
                    )

                    Divider()

                    if let workspace = coordinator.selectedWorkspace {
                        let monitor = coordinator.isWindowActive && workspace.canMonitorPresence
                        sectionContent(for: workspace)
                            .task(id: monitor ? ObjectIdentifier(workspace) : nil) {
                                if monitor { await workspace.monitorPresence() }
                            }
                            .id(workspace.activeSection.isChat ? nil : ObjectIdentifier(workspace))
                    } else {
                        ContentUnavailableView(
                            "No Active Workspace",
                            systemImage: "tray",
                            description: Text("Add an account to start reading chats, calendar events, and mail.")
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(TeamsPalette.canvas)
                    }
                }
            }
            .background(TeamsPalette.canvas)

            if !coordinator.alerts.isEmpty {
                InAppAlertOverlay(coordinator: coordinator)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            if coordinator.isQuickSwitcherPresented || coordinator.isMessageSearchPresented {
                SearchOverlay(
                    coordinator: coordinator,
                    focusedTarget: $focusedTarget,
                    onDismiss: restoreFocusAfterModal
                )
            }
        }
        .background(
            WindowActivityObserver { active in
                coordinator.setWindowActive(active)
            }
            .frame(width: 0, height: 0)
        )
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            coordinator.orderedWorkspaces.forEach { $0.flushDrafts() }
        }
        .sheet(isPresented: $coordinator.isConnectAccountPresented) {
            ConnectWorkAccountSheet(coordinator: coordinator)
        }
        .onChange(of: coordinator.isQuickSwitcherPresented) { _, isPresented in
            if isPresented {
                coordinator.isMessageSearchPresented = false
                capturePreviousFocus()
                focusedTarget = .quickSwitcher
            }
        }
        .onChange(of: coordinator.isMessageSearchPresented) { _, isPresented in
            if isPresented {
                coordinator.isQuickSwitcherPresented = false
                capturePreviousFocus()
                focusedTarget = .messageSearch
            }
        }
    }

    @ViewBuilder
    private func sectionContent(for workspace: AccountWorkspace) -> some View {
        switch workspace.activeSection {
        case .activity:
            ActivityView(coordinator: coordinator, workspace: workspace)
        case .chat, .direct, .groups, .meetings, .channels:
            HStack(spacing: 0) {
                SidebarView(
                    workspace: workspace,
                    focusedTarget: $focusedTarget
                )
                .id(ObjectIdentifier(workspace))
                .frame(width: 306)

                Divider()

                TimelineView(
                    coordinator: coordinator,
                    workspace: workspace,
                    focusedTarget: $focusedTarget
                )
            }
            .task(id: coordinator.isWindowActive ? ObjectIdentifier(workspace) : nil) {
                if coordinator.isWindowActive { await workspace.refreshChatsIfStale() }
            }
        case .calendar:
            CalendarView(coordinator: coordinator, workspace: workspace)
        case .calls:
            CallsView(workspace: workspace)
        case .mail:
            MailView(workspace: workspace)
        }
    }

    private func capturePreviousFocus() {
        if let current = focusedTarget, current != .quickSwitcher, current != .messageSearch {
            previousFocusTarget = current
        }
    }

    private func restoreFocusAfterModal() {
        coordinator.isQuickSwitcherPresented = false
        coordinator.isMessageSearchPresented = false
        focusedTarget = previousFocusTarget
    }
}
