import Foundation
import Testing
@testable import TeamsLiteCore

@Suite("Event Deduplication, Unread State, and Alert Routing")
struct EventRoutingTests {
    @Test("Duplicate event delivery while other account has focus produces one unread item and one alert")
    @MainActor
    func duplicateEventProducesSingleUnreadAndSingleAlert() async throws {
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator(sameTenant: false)
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let harbor = try #require(coordinator.orderedWorkspaces.last)
        let cedarService = try #require(services[cedar.accountID])

        // Focus Harbor.
        coordinator.selectAccount(harbor.accountID)
        #expect(coordinator.selectedAccountID == harbor.accountID)

        let general = ChatID("general")
        let unreadBefore = try #require(cedar.conversation(for: general)?.unreadCount)
        let lastReadBefore = cedar.conversation(for: general)?.lastReadMessageID

        let message = ChatMessage(
            key: MessageKey(accountID: cedar.accountID, chatID: general, messageID: MessageID("dup-m1")),
            senderName: "Elena Novak",
            isFromCurrentUser: false,
            body: "Deduplicated incoming message",
            timestamp: DemoFixtures.baseDate.addingTimeInterval(600)
        )
        let duplicateEvent = ChatEvent(
            eventID: EventID("evt-dup-1"),
            accountID: cedar.accountID,
            sessionGeneration: cedar.sessionGeneration,
            chatID: general,
            payload: .messageReceived(message)
        )

        // Emit two identical copies of the same event.
        await cedarService.emitRawEvent(duplicateEvent)
        await cedarService.emitRawEvent(duplicateEvent)

        for _ in 0..<20 where coordinator.alerts.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        // Give any accidental second delivery a chance to arrive.
        try await Task.sleep(for: .milliseconds(30))

        #expect(cedar.messages(for: general).filter { $0.messageID == MessageID("dup-m1") }.count == 1)
        #expect(cedar.conversation(for: general)?.unreadCount == unreadBefore + 1)
        #expect(cedar.conversation(for: general)?.lastReadMessageID == lastReadBefore)
        #expect(coordinator.alerts.count == 1)
        #expect(coordinator.alerts.first?.accountName == "Cedar")
    }

    @Test("Clicking an alert with a colliding chat ID opens the exact named account and conversation")
    @MainActor
    func alertClickRoutesCollidingChatIDToExactAccount() async throws {
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator(sameTenant: false)
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let harbor = try #require(coordinator.orderedWorkspaces.last)
        let cedarService = try #require(services[cedar.accountID])

        // Focus Harbor's #general while Cedar is on dm-elena.
        coordinator.selectAccount(harbor.accountID)
        harbor.selectConversation(ChatID("general"))
        #expect(cedar.selectedChatID == ChatID("dm-elena"))

        _ = await cedarService.injectIncomingMessage(
            chatID: ChatID("general"),
            messageID: MessageID("route-1"),
            senderName: "Mei Chen",
            body: "Routing check for Cedar #general",
            eventID: EventID("evt-route-1"),
            sessionGeneration: cedar.sessionGeneration
        )

        for _ in 0..<20 where coordinator.alerts.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }

        let alert = try #require(coordinator.alerts.first)
        #expect(alert.accountName == "Cedar")
        #expect(alert.destination.accountID == cedar.accountID)
        #expect(alert.destination.chatID == ChatID("general"))

        let opened = coordinator.openAlert(alert)
        #expect(opened)
        #expect(coordinator.selectedAccountID == cedar.accountID)
        #expect(cedar.selectedChatID == ChatID("general"))
        #expect(cedar.conversation(for: ChatID("general"))?.unreadCount == 0)
        #expect(cedar.conversation(for: ChatID("general"))?.lastReadMessageID == MessageID("route-1"))
        #expect(harbor.selectedChatID == ChatID("general"))
    }

    @Test("Only a visible, focused conversation advances read position")
    @MainActor
    func readPositionOnlyAdvancesWhenWindowIsActiveAndConversationFocused() async throws {
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator(sameTenant: false)
        await coordinator.loadAll()

        let cedar = try #require(coordinator.selectedWorkspace)
        let cedarService = try #require(services[cedar.accountID])
        let dmElena = ChatID("dm-elena")

        // Deactivate window while dm-elena is selected.
        coordinator.setWindowActive(false)
        let lastReadBefore = cedar.conversation(for: dmElena)?.lastReadMessageID

        _ = await cedarService.injectIncomingMessage(
            chatID: dmElena,
            messageID: MessageID("bg-1"),
            senderName: "Elena Novak",
            body: "Arrived while window was unfocused",
            eventID: EventID("evt-bg-1"),
            sessionGeneration: cedar.sessionGeneration
        )

        for _ in 0..<20 where (cedar.conversation(for: dmElena)?.unreadCount ?? 0) == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(cedar.conversation(for: dmElena)?.unreadCount == 1)
        #expect(cedar.conversation(for: dmElena)?.lastReadMessageID == lastReadBefore)

        // Focusing the window advances read position and clears unread.
        coordinator.setWindowActive(true)
        #expect(cedar.conversation(for: dmElena)?.unreadCount == 0)
        #expect(cedar.conversation(for: dmElena)?.lastReadMessageID == MessageID("bg-1"))
    }
}
