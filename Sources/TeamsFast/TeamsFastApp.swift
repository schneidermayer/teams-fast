import AppKit
import SwiftUI
import TeamsFastCore

@MainActor
final class TeamsFastAppDelegate: NSObject, NSApplicationDelegate {
    weak var coordinator: AppCoordinator?
    var showWindow: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.applicationIconImage = AppIcon.image(size: 512, paddedForDock: true)
        guard let coordinator else { return }
        Task {
            for workspace in coordinator.orderedWorkspaces where coordinator.isDemoAccount(workspace.accountID) {
                await workspace.loadInitial()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !flag, let showWindow else { return true }
        showWindow()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator?.orderedWorkspaces.forEach { $0.flushDrafts() }
    }
}

struct TeamsFastApp: App {
    @NSApplicationDelegateAdaptor(TeamsFastAppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @State private var coordinator: AppCoordinator

    init() {
        let credentialStore = InMemoryCredentialStore(backedBy: KeychainCredentialStore())
        let appSupport = FileAccountCacheStore.defaultApplicationSupportDirectory()
        let cacheStore = FileAccountCacheStore(baseDirectory: appSupport)
        let accountRegistry = FileAccountRegistryStore(baseDirectory: appSupport)

        let coordinator = AppCoordinator(
            credentialStore: credentialStore,
            cacheStore: cacheStore,
            accountRegistry: accountRegistry
        )

        let isDemoLaunch = Bundle.main.bundleURL.pathExtension != "app" || CommandLine.arguments.contains("--demo")
        let restored = isDemoLaunch ? [] : coordinator.restorePersistedAccounts()

        if let firstRestored = restored.first {
            coordinator.selectAccount(firstRestored.accountID)
        } else {
            let pair = DemoFixtures.makeDemoPair()
            for seed in [pair.cedar, pair.harbor] {
                let service = DemoChatService(seed: seed)
                coordinator.addAccount(profile: seed.profile, service: service, useCache: false)
            }
        }

        _coordinator = State(initialValue: coordinator)
        appDelegate.coordinator = coordinator
        coordinator.setNotificationDeliverer(NativeNotificationBridge(coordinator: coordinator) { [weak appDelegate] in
            appDelegate?.showWindow?()
        })
    }

    var body: some Scene {
        Window("teams-fast", id: "main") {
            MainWindowView(coordinator: coordinator)
                .frame(minWidth: 860, minHeight: 560)
                .onAppear {
                    appDelegate.showWindow = { [openWindow] in
                        openWindow(id: "main")
                        NSApplication.shared.activate()
                    }
                }
        }
        .defaultSize(width: 1180, height: 760)
        .commands {
            TeamsFastCommands(coordinator: coordinator)
        }
    }
}

struct TeamsFastCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    let coordinator: AppCoordinator

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Show teams-fast") { openWindow(id: "main") }
                .keyboardShortcut("n", modifiers: .command)
        }

        CommandGroup(replacing: .appTermination) {
            Button(AppVersion.quitMenuTitle()) {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: .command)
        }

        CommandMenu("Navigate") {
            Button("Quick Switcher") {
                coordinator.isQuickSwitcherPresented.toggle()
            }
            .keyboardShortcut("k", modifiers: .command)

            Button("Search Workspace") {
                coordinator.messageSearchScope = .currentWorkspace
                coordinator.isMessageSearchPresented = true
            }
            .keyboardShortcut("f", modifiers: .command)

            Button("Search All Workspaces") {
                coordinator.messageSearchScope = .allWorkspaces
                coordinator.isMessageSearchPresented = true
            }
            .keyboardShortcut("f", modifiers: [.command, .shift])

            Divider()

            Button("Next Unread Conversation") {
                coordinator.navigateToUnread()
            }
            .keyboardShortcut(.downArrow, modifiers: [.command, .option])

            Button("Previous Unread Conversation") {
                coordinator.navigateToUnread(direction: .previous)
            }
            .keyboardShortcut(.upArrow, modifiers: [.command, .option])

            Button("Mark Conversation Read") {
                if let workspace = coordinator.selectedWorkspace, let chatID = workspace.selectedChatID {
                    workspace.markConversationRead(chatID)
                }
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(coordinator.selectedWorkspace?.activeSection.isChat != true ||
                      coordinator.selectedWorkspace?.selectedConversation == nil)

            Button("Mark All Chats and Channels as Read") {
                coordinator.selectedWorkspace?.markAllRead()
            }
            .keyboardShortcut("r", modifiers: [.command, .option, .shift])
            .disabled(coordinator.selectedWorkspace?.hasUnreadConversations != true)

            Button("Refresh Workspace") {
                Task { @MainActor in
                    await coordinator.selectedWorkspace?.refresh()
                }
            }
            .keyboardShortcut("r", modifiers: .command)

            Divider()

            let shortcuts: [WorkspaceSection] = [.activity, .chat, .calendar, .mail, .calls, .direct, .groups, .meetings, .channels]
            ForEach(Array(shortcuts.enumerated()), id: \.element.id) { index, section in
                Button("Go to \(section.title)") {
                    coordinator.selectedWorkspace?.showSection(section)
                }
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .option])
            }

            Divider()

            ForEach(Array(coordinator.orderedWorkspaces.enumerated()), id: \.element.id) { index, workspace in
                if index < 9 {
                    Button("Switch to \(workspace.profile.displayName)") {
                        coordinator.selectAccount(at: index)
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                }
            }
        }

        CommandMenu("Accounts") {
            Button("Connect Work Account (Preview)…") {
                coordinator.isConnectAccountPresented = true
            }

            if let selected = coordinator.selectedWorkspace {
                Button("Remove \(selected.profile.displayName)") {
                    coordinator.removeAccount(selected.accountID)
                }
            }
        }

        if let account = coordinator.selectedWorkspace, coordinator.isDemoAccount(account.accountID) {
            CommandMenu("Demo") {
                Button("Inject Message in Other Account") {
                    Task { await coordinator.injectDemoMessageIntoOtherAccount() }
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                Button("Fail Next Send Once") {
                    Task { await coordinator.failNextSendOnceInSelectedAccount() }
                }
                Button(account.connectionState.isConnected ? "Simulate Offline" : "Reconnect") {
                    Task { await coordinator.toggleAvailability(for: account.accountID) }
                }
            }
        }
    }
}
