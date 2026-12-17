import Foundation
import Testing
@testable import TeamsFastCore

@Suite("Navigation, Quick Switcher, and Drafts")
struct NavigationAndDraftTests {
    @Test("Sidebar sections separate chats, remember selections per account and preserve drafts")
    @MainActor
    func sidebarSections() async throws {
        let (app, _) = AppCoordinator.makeDemoCoordinator()
        await app.loadAll()
        let cedar = app.orderedWorkspaces[0], harbor = app.orderedWorkspaces[1]
        let chats = cedar.conversations
        #expect(chats.filter(WorkspaceSection.chat.includes).map(\.section) == [.direct, .groups, .meetings])
        #expect(chats.filter(WorkspaceSection.groups.includes).map(\.title) == ["Release Triage"])
        #expect(chats.filter(WorkspaceSection.meetings.includes).map(\.title) == ["Weekly Engineering Sync"])
        #expect(chats.filter(WorkspaceSection.channels.includes).count == 2)

        cedar.showSection(.direct)
        #expect(cedar.selectedConversation?.kind == .direct)
        cedar.showSection(.groups)
        #expect(cedar.selectedChatID == nil)
        let group = ChatID("grp-release")
        cedar.selectConversation(group)
        let selected = try #require(cedar.selectedConversation)
        #expect(cedar.participantNames(in: selected).contains("Mei Chen"))
        #expect(harbor.participantNames(in: selected).isEmpty)
        cedar.setDraftText("Unsent", for: group)
        cedar.showSection(.channels)
        cedar.selectConversation(ChatID("general"))
        cedar.showSection(.mail)
        cedar.showSection(.groups)
        #expect(cedar.selectedChatID == group)
        #expect(cedar.draft(for: group).text == "Unsent")
        cedar.showSection(.channels)
        #expect(cedar.selectedChatID == ChatID("general"))
        harbor.showSection(.channels)
        #expect(harbor.selectedChatID == nil)
        cedar.showSection(.chat)
        #expect(cedar.selectedChatID == group)
        #expect(await cedar.teamPhoto(for: "offline") == nil)
    }

    @Test("⌘K opens channel, thread reply attaches to parent, and previous chat draft survives")
    @MainActor
    func quickSwitchChannelThreadReplyPreservesDraft() async throws {
        let (coordinator, _) = AppCoordinator.makeDemoCoordinator()
        await coordinator.loadAll()

        let cedar = try #require(coordinator.selectedWorkspace)
        let dmElena = ChatID("dm-elena")
        let general = ChatID("general")
        let m1 = MessageID("m1")

        #expect(cedar.selectedChatID == dmElena)
        cedar.setDraftText("Draft for Elena before jumping", for: dmElena)

        let results = coordinator.quickSwitchResults(matching: "general")
        let match = try #require(results.first)
        #expect(match.destination.chatID == general)
        #expect(coordinator.openDestination(match.destination))
        #expect(cedar.selectedChatID == general)
        #expect(cedar.activeSection == .channels)

        cedar.setReplyingTo(m1, for: general)
        cedar.setDraftText("Thread reply from ⌘K test", for: general)
        let sendTask = try #require(cedar.sendDraft(for: general))
        #expect(await sendTask.value)

        let replies = cedar.threadReplies(for: general, rootMessageID: m1)
        #expect(replies.contains(where: { $0.body == "Thread reply from ⌘K test" && $0.parentMessageID == m1 }))

        cedar.selectConversation(dmElena)
        #expect(cedar.draft(for: dmElena).text == "Draft for Elena before jumping")
    }

    @Test("Switching accounts preserves selected chat, draft text, scroll anchor, and performs no reload")
    @MainActor
    func switchingAccountsPreservesStateWithoutReload() async throws {
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator()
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

        coordinator.selectAccount(at: 1)
        #expect(coordinator.selectedAccountID == harbor.accountID)
        #expect(harbor.selectedChatID == ChatID("dm-sara"))
        #expect(harbor.draft(for: ChatID("dm-sara")).isEmpty)
        #expect(harbor.draft(for: ChatID("grp-release")).isEmpty)

        harbor.setDraftText("Harbor draft for Sara", for: ChatID("dm-sara"))
        harbor.setScrollAnchor(ScrollAnchor(messageID: MessageID("s2"), offsetFromBottom: 18), for: ChatID("dm-sara"))

        coordinator.selectAccount(at: 0)
        #expect(coordinator.selectedAccountID == cedar.accountID)
        #expect(cedar.selectedChatID == ChatID("grp-release"))
        #expect(cedar.draft(for: ChatID("grp-release")).text == "Cedar draft in Release Triage")
        #expect(cedar.scrollAnchorsByChat[ChatID("grp-release")]?.messageID == MessageID("r2"))
        #expect(cedar.scrollAnchorsByChat[ChatID("grp-release")]?.offsetFromBottom == 42)

        #expect(harbor.draft(for: ChatID("dm-sara")).text == "Harbor draft for Sara")
        #expect(harbor.scrollAnchorsByChat[ChatID("dm-sara")]?.messageID == MessageID("s2"))

        #expect(await cedarService.listConversationsCallCount == cedarLoadsAfterInit)
        #expect(await harborService.listConversationsCallCount == harborLoadsAfterInit)
    }

    @Test("Unread count changes in another chat do not disturb current selection")
    @MainActor
    func selectionRemainsStableWhenCountsChange() async throws {
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator()
        await coordinator.loadAll()

        let cedar = try #require(coordinator.selectedWorkspace)
        let cedarService = try #require(services[cedar.accountID])
        let dmElena = ChatID("dm-elena")
        let general = ChatID("general")

        #expect(cedar.selectedChatID == dmElena)
        let unreadBefore = try #require(cedar.conversation(for: general)?.unreadCount)

        await cedarService.injectIncomingMessage(
            chatID: general,
            messageID: MessageID("stable-1"),
            senderName: "Tariq Haddad",
            body: "Count bump in #general",
            eventID: EventID("evt-stable-1"),
            sessionGeneration: cedar.sessionGeneration
        )

        for _ in 0..<20 where (cedar.conversation(for: general)?.unreadCount ?? 0) == unreadBefore {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(cedar.conversation(for: general)?.unreadCount == unreadBefore + 1)
        #expect(cedar.selectedChatID == dmElena)
    }
}
