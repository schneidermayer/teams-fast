import SwiftUI
import TeamsLiteCore

struct MainWindowView: View {
    let coordinator: AppCoordinator

    @FocusState private var focusedTarget: FocusTarget?
    @State private var previousFocusTarget: FocusTarget = .composer

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                SidebarView(
                    coordinator: coordinator,
                    focusedTarget: $focusedTarget,
                    onOpenQuickSwitcher: openQuickSwitcher
                )
                .frame(width: 276)

                Divider()

                if let workspace = coordinator.selectedWorkspace {
                    TimelineView(
                        coordinator: coordinator,
                        workspace: workspace,
                        focusedTarget: $focusedTarget
                    )
                } else {
                    ContentUnavailableView(
                        "No Active Workspace",
                        systemImage: "tray",
                        description: Text("Add an account to start reading conversations.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Color(nsColor: .windowBackgroundColor))

            if !coordinator.alerts.isEmpty {
                InAppAlertOverlay(coordinator: coordinator)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            if coordinator.isQuickSwitcherPresented {
                QuickSwitcherView(
                    coordinator: coordinator,
                    focusedTarget: $focusedTarget,
                    onDismissRestoreFocus: restoreFocusAfterModal,
                    onOpenedConversation: {
                        coordinator.isQuickSwitcherPresented = false
                        focusedTarget = .composer
                    }
                )
            }

            if coordinator.isMessageSearchPresented {
                MessageSearchView(
                    coordinator: coordinator,
                    focusedTarget: $focusedTarget,
                    onDismissRestoreFocus: restoreFocusAfterModal,
                    onOpenedResult: {
                        coordinator.isMessageSearchPresented = false
                        focusedTarget = .composer
                    }
                )
            }
        }
        .background(
            WindowActivityObserver { active in
                coordinator.setWindowActive(active)
            }
            .frame(width: 0, height: 0)
        )
        .sheet(
            isPresented: Binding(
                get: { coordinator.isConnectAccountPresented },
                set: { coordinator.isConnectAccountPresented = $0 }
            )
        ) {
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

    private func capturePreviousFocus() {
        if let current = focusedTarget, current != .quickSwitcher, current != .messageSearch {
            previousFocusTarget = current
        }
    }

    private func openQuickSwitcher() {
        capturePreviousFocus()
        coordinator.isMessageSearchPresented = false
        coordinator.isQuickSwitcherPresented = true
        focusedTarget = .quickSwitcher
    }

    private func restoreFocusAfterModal() {
        coordinator.isQuickSwitcherPresented = false
        coordinator.isMessageSearchPresented = false
        focusedTarget = previousFocusTarget
    }
}
