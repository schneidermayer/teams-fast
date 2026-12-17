import Foundation
import Testing
@testable import TeamsFastCore

@Suite("Local Search, Reactions, Unread Navigation, and Reading Position")
struct SearchReactionsUnreadTests {
    @Test("Chat search follows the selected account and excludes other conversations")
    @MainActor
    func searchThisChat() async throws {
        let (app, _) = AppCoordinator.makeDemoCoordinator(sameTenant: true)
        await app.loadAll()
        let cedar = try #require(app.selectedWorkspace)
        #expect(app.searchMessages(matching: "Escape focus restore", scope: .currentChat).isEmpty)
        cedar.selectConversation(ChatID("general"))
        let results = app.searchMessages(matching: "Escape focus restore", scope: .currentChat)
        #expect(results.count == 1)
        #expect(results.first?.id.conversationKey == cedar.selectedConversation?.key)
        #expect(app.searchMail(matching: "Elena", scope: .currentChat).isEmpty)
        #expect(app.searchCalendar(matching: "Elena", scope: .currentChat).isEmpty)
        cedar.showSection(.mail)
        #expect(app.searchMessages(matching: "Escape focus restore", scope: .currentChat).isEmpty)
        app.selectAccount(at: 1)
        app.selectedWorkspace?.selectConversation(ChatID("general"))
        #expect(app.searchMessages(matching: "Escape focus restore", scope: .currentChat).isEmpty)
    }

    @Test("Bounded search returns the newest matches across chats and accounts")
    @MainActor
    func searchLimit() async {
        let pair = DemoFixtures.makeBenchmarkPair(conversationsPerAccount: 8, messagesPerConversation: 30)
        let (app, _) = AppCoordinator.makeCoordinator(from: [pair.cedar, pair.harbor])
        await app.loadAll()
        let all = app.searchMessages(matching: "isolated", scope: .allWorkspaces, limit: .max)
        #expect(all.count == 480)
        for limit in [1, 5, 60] {
            #expect(app.searchMessages(matching: "isolated", scope: .allWorkspaces, limit: limit) == Array(all.prefix(limit)))
        }
    }

    @Test("Current-workspace search stays isolated; all-workspace search labels both accounts and jumps to thread reply")
    @MainActor
    func localSearchIsolationAndThreadJump() async throws {
        let (coordinator, _) = AppCoordinator.makeDemoCoordinator()
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let harbor = try #require(coordinator.orderedWorkspaces.last)
        #expect(coordinator.selectedAccountID == cedar.accountID)

        #expect(coordinator.searchMessages(matching: "Elena", limit: -1).isEmpty)
        #expect(coordinator.searchMessages(matching: "Elena", scope: .allWorkspaces, limit: 0).isEmpty)

        let cedarOnly = coordinator.searchMessages(matching: "telemetry", scope: .currentWorkspace)
        #expect(cedarOnly.isEmpty)

        let acrossAll = coordinator.searchMessages(matching: "telemetry", scope: .allWorkspaces)
        #expect(!acrossAll.isEmpty)
        #expect(acrossAll.allSatisfy { $0.accountName == "Harbor" && $0.destination.accountID == harbor.accountID })

        let replyMatches = coordinator.searchMessages(matching: "Escape focus restore", scope: .currentWorkspace)
        let replyMatch = try #require(replyMatches.first)
        #expect(replyMatch.isThreadReply)
        #expect(replyMatch.destination.chatID == ChatID("general"))
        #expect(replyMatch.destination.threadRootMessageID == MessageID("m1"))
        #expect(replyMatch.destination.targetMessageID == MessageID("m1-r1"))

        let chat = replyMatch.destination.chatID
        cedar.setDraftText("Unsent reply", for: chat)
        cedar.setReplyingTo(MessageID("m2"), for: chat)
        let draft = cedar.draft(for: chat)
        #expect(coordinator.openDestination(replyMatch.destination))
        #expect(cedar.draft(for: chat) == draft)
        #expect(cedar.selectedChatID == ChatID("general"))
        #expect(coordinator.highlightedMessageKey == replyMatch.id)
        #expect(coordinator.scrollTargetMessageKey == replyMatch.id)
    }

    @Test("Local search finds names, previews and meetings only within the selected scope")
    @MainActor
    func scopedLocalSearch() async throws {
        let (coordinator, _) = AppCoordinator.makeDemoCoordinator()
        await coordinator.loadAll()
        let harbor = try #require(coordinator.orderedWorkspaces.last)
        #expect(coordinator.quickSwitchResults(matching: "Lukas Weber").isEmpty)
        let groups = coordinator.quickSwitchResults(matching: "Lukas Weber", scope: .allWorkspaces)
        #expect(groups.contains { $0.kind == .group && $0.id.accountID == harbor.accountID })
        let channels = coordinator.quickSwitchResults(matching: "shift journal", scope: .allWorkspaces)
        #expect(channels.map(\.id) == [ConversationKey(accountID: harbor.accountID, chatID: ChatID("general"))])
        #expect(coordinator.quickSwitchResults(matching: "Elena").first?.kind == .direct)

        #expect(coordinator.searchCalendar(matching: "Harbor Ops Deck").isEmpty)
        let meetings = coordinator.searchCalendar(matching: "Harbor Ops Deck", scope: .allWorkspaces)
        let hit = try #require(meetings.first)
        #expect(hit.event.key.accountID == harbor.accountID)
        #expect(coordinator.openCalendarEvent(
            accountID: hit.event.key.accountID, sessionGeneration: hit.sessionGeneration, eventID: hit.event.eventID
        ))
        #expect(coordinator.selectedAccountID == harbor.accountID)
        #expect(harbor.calendarFocusDate == hit.event.start)
        #expect(harbor.selectedCalendarEvent?.key == hit.event.key)
        #expect(coordinator.searchCalendar(matching: "jonas@harborlabs.example").count == 2)
    }

    @Test("Toggle reaction adds, removes, stays isolated on colliding general/m1, and rolls back on failure")
    @MainActor
    func reactionsLifecycleAndIsolation() async throws {
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator()
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let harbor = try #require(coordinator.orderedWorkspaces.last)
        let cedarService = try #require(services[cedar.accountID])

        let general = ChatID("general")
        let m1 = MessageID("m1")

        let addTask = try #require(cedar.toggleReaction(emoji: "🚀", on: m1, in: general))
        #expect(await addTask.value)

        let cedarM1AfterAdd = try #require(cedar.messages(for: general).first(where: { $0.messageID == m1 }))
        let harborM1 = try #require(harbor.messages(for: general).first(where: { $0.messageID == m1 }))
        #expect(cedarM1AfterAdd.reactions.contains(where: { $0.emoji == "🚀" && $0.contains(userID: cedar.profile.userID) }))
        #expect(!harborM1.reactions.contains(where: { $0.emoji == "🚀" }))

        let removeTask = try #require(cedar.toggleReaction(emoji: "🚀", on: m1, in: general))
        #expect(await removeTask.value)
        let cedarM1AfterRemove = try #require(cedar.messages(for: general).first(where: { $0.messageID == m1 }))
        #expect(!cedarM1AfterRemove.reactions.contains(where: { $0.emoji == "🚀" }))

        await cedarService.setFailNextReactionOnce(reason: "Reaction failed")
        let failingTask = try #require(cedar.toggleReaction(emoji: "❤️", on: m1, in: general))
        #expect(!(await failingTask.value))
        let cedarM1AfterFail = try #require(cedar.messages(for: general).first(where: { $0.messageID == m1 }))
        #expect(!cedarM1AfterFail.reactions.contains(where: { $0.emoji == "❤️" }))
        #expect(cedar.lastErrorMessage == "Reaction failed")
    }

    @Test("Rapid reactions preserve other users, other emoji and thread metadata")
    @MainActor
    func rapidReactions() async throws {
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator()
        await coordinator.loadAll()
        let workspace = try #require(coordinator.selectedWorkspace)
        let service = try #require(services[workspace.accountID])
        let chat = ChatID("general")
        let id = MessageID("m1-r1")
        workspace.selectConversation(chat)
        let before = workspace.timelineSnapshot(for: chat)
        let index = try #require(before.rowIndexByMessageID[id])
        let key = before.rows[index].id
        let peer = ReactionReactor(userID: UserID("other"), displayName: "Other")
        await service.suspendNextSend()
        let first = try #require(workspace.toggleReaction(emoji: "❤️", on: id, in: chat))
        await service.waitUntilSendSuspended()
        await workspace.refresh()
        #expect(workspace.timelineSnapshot(for: chat).rows[index].message.hasReaction("❤️", from: workspace.profile.userID))
        let second = try #require(workspace.toggleReaction(emoji: "👏", on: id, in: chat))
        let undo = try #require(workspace.toggleReaction(emoji: "❤️", on: id, in: chat))
        workspace.handleEvent(ChatEvent(
            eventID: EventID("remote"), accountID: key.accountID,
            sessionGeneration: workspace.sessionGeneration, chatID: chat,
            payload: .reactionUpdated(messageKey: key, emoji: "👏", reactor: peer, isAdded: true)
        ))
        let optimistic = workspace.timelineSnapshot(for: chat)
        #expect(optimistic.rows[index].message.reactions.map(\.count) == [2])
        await service.resumeSuspendedSend()
        #expect(await first.value)
        #expect(await second.value)
        #expect(await undo.value)
        #expect(workspace.timelineSnapshot(for: chat) == optimistic)
        #expect(optimistic.rows[index].isReply)
        #expect(optimistic.rows.first?.meetingURL == before.rows.first?.meetingURL)
        let page = try await service.fetchMessages(for: Destination(
            accountID: key.accountID, sessionGeneration: workspace.sessionGeneration, chatID: chat
        ), limit: 20)
        let server = try #require(page.messages.first { $0.key == key })
        #expect(server.reactions.map(\.emoji) == ["👏"])
    }

    @Test("Incoming reaction events deduplicate and reject stale session generations")
    @MainActor
    func incomingReactionEventDeduplicationAndGenerationGuard() async throws {
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator()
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
        await cedarService.emitRawEvent(validEvent)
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
        let (coordinator, _) = AppCoordinator.makeDemoCoordinator()
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let harbor = try #require(coordinator.orderedWorkspaces.last)

        let first = try #require(coordinator.navigateToUnread())
        #expect(first.accountID == cedar.accountID)
        #expect(first.chatID == ChatID("grp-release"))
        #expect(cedar.conversation(for: ChatID("grp-release"))?.unreadCount == 0)

        let second = try #require(coordinator.navigateToUnread())
        #expect(second.accountID == cedar.accountID)
        #expect(second.chatID == ChatID("general"))
        #expect(cedar.conversation(for: ChatID("general"))?.unreadCount == 0)

        let third = try #require(coordinator.navigateToUnread())
        #expect(third.accountID == harbor.accountID)
        #expect(third.chatID == ChatID("general"))
        #expect(coordinator.selectedAccountID == harbor.accountID)
        #expect(harbor.conversation(for: ChatID("general"))?.unreadCount == 0)

        #expect(coordinator.navigateToUnread() == nil)
    }

    @Test("Scrolled-up focused conversation preserves reading position on incoming message and tracks unseen below")
    @MainActor
    func readingPositionPreservedWhenScrolledUp() async throws {
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator()
        await coordinator.loadAll()

        let cedar = try #require(coordinator.selectedWorkspace)
        let cedarService = try #require(services[cedar.accountID])
        let dmElena = ChatID("dm-elena")

        let scrolledUpAnchor = ScrollAnchor(messageID: MessageID("e1"), offsetFromBottom: 240, isPinnedToBottom: false)
        cedar.updateScrollAnchor(scrolledUpAnchor, for: dmElena)
        let lastReadBefore = cedar.conversation(for: dmElena)?.lastReadMessageID

        await cedarService.injectIncomingMessage(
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

        #expect(cedar.scrollAnchorsByChat[dmElena] == scrolledUpAnchor)
        #expect(cedar.unseenBelowCount(for: dmElena) == 1)
        #expect(cedar.conversation(for: dmElena)?.lastReadMessageID == lastReadBefore)

        cedar.jumpToBottom(for: dmElena)
        #expect(cedar.unseenBelowCount(for: dmElena) == 0)
        #expect(cedar.scrollAnchorsByChat[dmElena]?.isPinnedToBottom == true)
        #expect(cedar.conversation(for: dmElena)?.lastReadMessageID == MessageID("scroll-preserve-1"))
    }
}
