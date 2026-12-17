import AppKit
import SwiftUI
import Testing
import TeamsFastCore
@testable import TeamsFast

@Suite(.enabled(if: ProcessInfo.processInfo.environment["TEAMS_FAST_UI_TESTS"] == "1"))
@MainActor
struct WindowTests {
    @Test("The last window can close and reopen from the Dock")
    func closeAndReopen() async throws {
        let app = NSApplication.shared
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator()
        await coordinator.loadAll()
        let cedar = try #require(coordinator.selectedWorkspace)
        let chat = ChatID("general")
        cedar.selectConversation(chat)
        cedar.setDraftText("Unsent", for: chat)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = NSHostingView(rootView: MainWindowView(coordinator: coordinator))
        window.orderBack(nil)
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(window.isVisible)
        window.performClose(nil)
        #expect(!window.isVisible)

        let delegate = TeamsFastAppDelegate()
        delegate.showWindow = { window.orderBack(nil) }
        #expect(!delegate.applicationShouldTerminateAfterLastWindowClosed(app))
        #expect(delegate.applicationShouldHandleReopen(app, hasVisibleWindows: true))
        #expect(!window.isVisible)
        #expect(!delegate.applicationShouldHandleReopen(app, hasVisibleWindows: false))
        #expect(window.isVisible)
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(coordinator.selectedWorkspace === cedar)
        #expect(cedar.selectedChatID == chat)
        #expect(cedar.draft(for: chat).text == "Unsent")
        #expect(await services[cedar.accountID]?.listConversationsCallCount == 1)
    }

    @Test("Only a current notification reopens the target account and preserves the other draft")
    func notificationReopen() async throws {
        let (coordinator, _) = AppCoordinator.makeDemoCoordinator()
        await coordinator.loadAll()
        let cedar = try #require(coordinator.selectedWorkspace)
        let harbor = try #require(coordinator.orderedWorkspaces.last)
        let chat = ChatID("general")
        cedar.selectConversation(chat)
        cedar.setDraftText("Unsent", for: chat)
        coordinator.setWindowActive(false)
        coordinator.isMessageSearchPresented = true
        var opened = 0
        let bridge = NativeNotificationBridge(coordinator: coordinator) { opened += 1 }
        func destination(_ generation: SessionGeneration) -> Destination {
            Destination(accountID: harbor.accountID, sessionGeneration: generation, chatID: chat)
        }
        #expect(!bridge.open(destination(harbor.sessionGeneration.next())))
        #expect(opened == 0)
        #expect(coordinator.isMessageSearchPresented)
        #expect(coordinator.selectedWorkspace === cedar)
        #expect(bridge.open(destination(harbor.sessionGeneration)))
        #expect(opened == 1)
        #expect(!coordinator.isMessageSearchPresented)
        #expect(coordinator.selectedWorkspace === harbor)
        #expect(harbor.selectedChatID == chat)
        #expect(cedar.draft(for: chat).text == "Unsent")
        #expect(harbor.draft(for: chat).isEmpty)
    }
}
