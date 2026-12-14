import Foundation
import Testing
@testable import TeamsLiteCore

@Suite("Navigation, Quick Switcher, and Drafts")
struct NavigationAndDraftTests {
    @Test("⌘K opens channel, thread reply attaches to parent, and previous chat draft survives")
    @MainActor
    func quickSwitchChannelThreadReplyPreservesDraft() async throws {
        let (coordinator, _) = AppCoordinator.makeDemoCoordinator(sameTenant: false)
        await coordinator.loadAll()

        let cedar = try #require(coordinator.selectedWorkspace)
        let dmElena = ChatID("dm-elena")
        let general = ChatID("general")
        let m1 = MessageID("m1")

        #expect(cedar.selectedChatID == dmElena)
        cedar.setDraftText("Draft for Elena before jumping", for: dmElena)

        // Use ⌘K search to locate #general and open it.
        let results = coordinator.quickSwitchResults(matching: "general")
        let match = try #require(results.first)
        #expect(match.destination.chatID == general)
        #expect(coordinator.openDestination(match.destination))
        #expect(cedar.selectedChatID == general)

        // Reply in thread under m1.
        cedar.setReplyingTo(m1, for: general)
        cedar.setDraftText("Thread reply from ⌘K test", for: general)
        let sendTask = try #require(cedar.sendDraft(for: general))
        #expect(await sendTask.value)

        let replies = cedar.threadReplies(for: general, rootMessageID: m1)
        #expect(replies.contains(where: { $0.body == "Thread reply from ⌘K test" && $0.parentMessageID == m1 }))

        // Previous chat draft must survive intact.
        cedar.selectConversation(dmElena)
        #expect(cedar.draft(for: dmElena).text == "Draft for Elena before jumping")
    }

    @Test("Switching accounts preserves selected chat, draft text, scroll anchor, and performs no reload")
    @MainActor
    func switchingAccountsPreservesStateWithoutReload() async throws {
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator(sameTenant: false)
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let harbor = try #require(coordinator.orderedWorkspaces.last)
        let cedarService = try #require(services[cedar.accountID])
        let harborService = try #require(services[harbor.accountID])

        let cedarLoadsAfterInit = await cedarService.listConversationsCallCount
        let harborLoadsAfterInit = await harborService.listConversationsCallCount

        cedar.selectConversation(ChatID("grp-release"))
        cedar.setDraftText("Cedar draft in Release Triage", for: ChatID("grp-release"))
        cedar.setScrollAnchor(ScrollAnchor(messageID: MessageID("r2"), offsetFromBottom: 42), for: ChatID("grp-release"))

        // Switch to Harbor (⌘2)
        coordinator.selectAccount(at: 1)
        #expect(coordinator.selectedAccountID == harbor.accountID)
        #expect(harbor.selectedChatID == ChatID("dm-sara"))
        #expect(harbor.draft(for: ChatID("dm-sara")).isEmpty)
        #expect(harbor.draft(for: ChatID("grp-release")).isEmpty)

        harbor.setDraftText("Harbor draft for Sara", for: ChatID("dm-sara"))
        harbor.setScrollAnchor(ScrollAnchor(messageID: MessageID("s2"), offsetFromBottom: 18), for: ChatID("dm-sara"))

        // Switch back to Cedar (⌘1)
        coordinator.selectAccount(at: 0)
        #expect(coordinator.selectedAccountID == cedar.accountID)
        #expect(cedar.selectedChatID == ChatID("grp-release"))
        #expect(cedar.draft(for: ChatID("grp-release")).text == "Cedar draft in Release Triage")
        #expect(cedar.scrollAnchorsByChat[ChatID("grp-release")]?.messageID == MessageID("r2"))
        #expect(cedar.scrollAnchorsByChat[ChatID("grp-release")]?.offsetFromBottom == 42)

        // Harbor retains its own draft too.
        #expect(harbor.draft(for: ChatID("dm-sara")).text == "Harbor draft for Sara")
        #expect(harbor.scrollAnchorsByChat[ChatID("dm-sara")]?.messageID == MessageID("s2"))

        // Zero reloads occurred during account switches.
        #expect(await cedarService.listConversationsCallCount == cedarLoadsAfterInit)
        #expect(await harborService.listConversationsCallCount == harborLoadsAfterInit)
    }

    @Test("Unread count changes in another chat do not disturb current selection")
    @MainActor
    func selectionRemainsStableWhenCountsChange() async throws {
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator(sameTenant: false)
        await coordinator.loadAll()

        let cedar = try #require(coordinator.selectedWorkspace)
        let cedarService = try #require(services[cedar.accountID])
        let dmElena = ChatID("dm-elena")
        let general = ChatID("general")

        #expect(cedar.selectedChatID == dmElena)
        let unreadBefore = try #require(cedar.conversation(for: general)?.unreadCount)

        _ = await cedarService.injectIncomingMessage(
            chatID: general,
            messageID: MessageID("stable-1"),
            senderName: "Tariq Haddad",
            body: "Count bump in #general",
            eventID: EventID("evt-stable-1"),
            sessionGeneration: cedar.sessionGeneration
        )

        // Wait briefly for AsyncStream delivery.
        for _ in 0..<20 where (cedar.conversation(for: general)?.unreadCount ?? 0) == unreadBefore {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(cedar.conversation(for: general)?.unreadCount == unreadBefore + 1)
        #expect(cedar.selectedChatID == dmElena)
    }
}
