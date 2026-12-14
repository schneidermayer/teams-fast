import Foundation
import Testing
@testable import TeamsLiteCore

@Suite("Local Search, Reactions, Unread Navigation, and Reading Position")
struct SearchReactionsUnreadTests {
    @Test("Current-workspace search stays isolated; all-workspace search labels both accounts and jumps to thread reply")
    @MainActor
    func localSearchIsolationAndThreadJump() async throws {
        let (coordinator, _) = AppCoordinator.makeDemoCoordinator(sameTenant: false)
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let harbor = try #require(coordinator.orderedWorkspaces.last)
        #expect(coordinator.selectedAccountID == cedar.accountID)

        // Harbor-only term must NOT appear in Cedar current-workspace search.
        let cedarOnly = coordinator.searchMessages(matching: "telemetry", scope: .currentWorkspace)
        #expect(cedarOnly.isEmpty)

        // All-workspace search finds Harbor's messages with explicit account label.
        let acrossAll = coordinator.searchMessages(matching: "telemetry", scope: .allWorkspaces)
        #expect(!acrossAll.isEmpty)
        #expect(acrossAll.allSatisfy { $0.accountName == "Harbor" && $0.destination.accountID == harbor.accountID })

        // Searching a Cedar thread reply sets both threadRootMessageID and targetMessageID.
        let replyMatches = coordinator.searchMessages(matching: "Escape focus restore", scope: .currentWorkspace)
        let replyMatch = try #require(replyMatches.first)
        #expect(replyMatch.isThreadReply)
        #expect(replyMatch.destination.chatID == ChatID("general"))
        #expect(replyMatch.destination.threadRootMessageID == MessageID("m1"))
        #expect(replyMatch.destination.targetMessageID == MessageID("m1-r1"))

        let opened = coordinator.openDestination(replyMatch.destination)
        #expect(opened)
        #expect(cedar.selectedChatID == ChatID("general"))
        #expect(coordinator.highlightedMessageKey == replyMatch.id)
        #expect(coordinator.scrollTargetMessageKey == replyMatch.id)
    }

    @Test("Toggle reaction adds, removes, stays isolated on colliding general/m1, and rolls back on failure")
    @MainActor
    func reactionsLifecycleAndIsolation() async throws {
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator(sameTenant: false)
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let harbor = try #require(coordinator.orderedWorkspaces.last)
        let cedarService = try #require(services[cedar.accountID])

        let general = ChatID("general")
        let m1 = MessageID("m1")

        // Add 🚀 reaction in Cedar #general m1.
        let addTask = try #require(cedar.toggleReaction(emoji: "🚀", on: m1, in: general))
        #expect(await addTask.value)

        let cedarM1AfterAdd = try #require(cedar.messages(for: general).first(where: { $0.messageID == m1 }))
        let harborM1 = try #require(harbor.messages(for: general).first(where: { $0.messageID == m1 }))
        #expect(cedarM1AfterAdd.reactions.contains(where: { $0.emoji == "🚀" && $0.contains(userID: cedar.profile.userID) }))
        #expect(!harborM1.reactions.contains(where: { $0.emoji == "🚀" }))

        // Toggle 🚀 back off.
        let removeTask = try #require(cedar.toggleReaction(emoji: "🚀", on: m1, in: general))
        #expect(await removeTask.value)
        let cedarM1AfterRemove = try #require(cedar.messages(for: general).first(where: { $0.messageID == m1 }))
        #expect(!cedarM1AfterRemove.reactions.contains(where: { $0.emoji == "🚀" }))

        // Simulated failure rolls back optimistic reaction.
        await cedarService.setFailNextReactionOnce(reason: "Reaction failed")
        let failingTask = try #require(cedar.toggleReaction(emoji: "❤️", on: m1, in: general))
        #expect(!(await failingTask.value))
        let cedarM1AfterFail = try #require(cedar.messages(for: general).first(where: { $0.messageID == m1 }))
        #expect(!cedarM1AfterFail.reactions.contains(where: { $0.emoji == "❤️" }))
        #expect(cedar.lastErrorMessage == "Reaction failed")
    }

    @Test("Incoming reaction events deduplicate and reject stale session generations")
    @MainActor
    func incomingReactionEventDeduplicationAndGenerationGuard() async throws {
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator(sameTenant: false)
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let cedarService = try #require(services[cedar.accountID])
        let general = ChatID("general")
        let m1 = MessageID("m1")
        let reactor = ReactionReactor(userID: UserID("user-elena"), displayName: "Elena Novak")

        let staleEvent = ChatEvent(
            eventID: EventID("react-stale"),
            accountID: cedar.accountID,
            sessionGeneration: SessionGeneration(99),
            chatID: general,
            payload: .reactionUpdated(
                messageKey: MessageKey(accountID: cedar.accountID, chatID: general, messageID: m1),
                emoji: "🙏",
                reactor: reactor,
                isAdded: true
            )
        )
        await cedarService.emitRawEvent(staleEvent)
        try await Task.sleep(for: .milliseconds(25))
        let m1AfterStale = try #require(cedar.messages(for: general).first(where: { $0.messageID == m1 }))
        #expect(!m1AfterStale.reactions.contains(where: { $0.emoji == "🙏" }))

        let validEvent = await cedarService.injectIncomingReaction(
            chatID: general,
            messageID: m1,
            emoji: "🙏",
            reactor: reactor,
            isAdded: true,
            eventID: EventID("react-1"),
            sessionGeneration: cedar.sessionGeneration
        )
        await cedarService.emitRawEvent(validEvent) // duplicate
        for _ in 0..<20 {
            let msg = cedar.messages(for: general).first(where: { $0.messageID == m1 })
            if msg?.reactions.contains(where: { $0.emoji == "🙏" }) == true { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let m1AfterValid = try #require(cedar.messages(for: general).first(where: { $0.messageID == m1 }))
        let prayReaction = try #require(m1AfterValid.reactions.first(where: { $0.emoji == "🙏" }))
        #expect(prayReaction.count == 1)
    }

    @Test("Unread navigation steps across unread chats, hops to other account, and returns nil when all read")
    @MainActor
    func unreadKeyboardNavigation() async throws {
        let (coordinator, _) = AppCoordinator.makeDemoCoordinator(sameTenant: false)
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let harbor = try #require(coordinator.orderedWorkspaces.last)

        // Cedar starts on dm-elena (0 unread). Unreads: grp-release (1), #general (2). Harbor: #general (1).
        let first = try #require(coordinator.navigateToUnread(direction: .next, crossAccount: true))
        #expect(first.accountID == cedar.accountID)
        #expect(first.chatID == ChatID("grp-release"))
        #expect(cedar.conversation(for: ChatID("grp-release"))?.unreadCount == 0)

        let second = try #require(coordinator.navigateToUnread(direction: .next, crossAccount: true))
        #expect(second.accountID == cedar.accountID)
        #expect(second.chatID == ChatID("general"))
        #expect(cedar.conversation(for: ChatID("general"))?.unreadCount == 0)

        // Next unread crosses over to Harbor #general.
        let third = try #require(coordinator.navigateToUnread(direction: .next, crossAccount: true))
        #expect(third.accountID == harbor.accountID)
        #expect(third.chatID == ChatID("general"))
        #expect(coordinator.selectedAccountID == harbor.accountID)
        #expect(harbor.conversation(for: ChatID("general"))?.unreadCount == 0)

        // No unreads left anywhere.
        #expect(coordinator.navigateToUnread(direction: .next, crossAccount: true) == nil)
    }

    @Test("Scrolled-up focused conversation preserves reading position on incoming message and tracks unseen below")
    @MainActor
    func readingPositionPreservedWhenScrolledUp() async throws {
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator(sameTenant: false)
        await coordinator.loadAll()

        let cedar = try #require(coordinator.selectedWorkspace)
        let cedarService = try #require(services[cedar.accountID])
        let dmElena = ChatID("dm-elena")

        // Simulate user scrolled up reading e1.
        let scrolledUpAnchor = ScrollAnchor(messageID: MessageID("e1"), offsetFromBottom: 240, isPinnedToBottom: false)
        cedar.updateScrollAnchor(scrolledUpAnchor, for: dmElena)
        let lastReadBefore = cedar.conversation(for: dmElena)?.lastReadMessageID

        _ = await cedarService.injectIncomingMessage(
            chatID: dmElena,
            messageID: MessageID("scroll-preserve-1"),
            senderName: "Elena Novak",
            body: "New message while you are reading above",
            eventID: EventID("evt-scroll-1"),
            sessionGeneration: cedar.sessionGeneration
        )

        for _ in 0..<20 where cedar.unseenBelowCount(for: dmElena) == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }

        // Reading anchor and lastReadMessageID are preserved; unseenBelowCount increments.
        #expect(cedar.scrollAnchorsByChat[dmElena] == scrolledUpAnchor)
        #expect(cedar.unseenBelowCount(for: dmElena) == 1)
        #expect(cedar.conversation(for: dmElena)?.lastReadMessageID == lastReadBefore)

        // Jumping to bottom clears unseenBelowCount and advances read position.
        cedar.jumpToBottom(for: dmElena)
        #expect(cedar.unseenBelowCount(for: dmElena) == 0)
        #expect(cedar.scrollAnchorsByChat[dmElena]?.isPinnedToBottom == true)
        #expect(cedar.conversation(for: dmElena)?.lastReadMessageID == MessageID("scroll-preserve-1"))
    }
}
