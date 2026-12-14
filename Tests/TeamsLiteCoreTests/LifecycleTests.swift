import Foundation
import Testing
@testable import TeamsLiteCore

@Suite("Account Removal, Session Generation, and Availability")
struct LifecycleTests {
    @Test("Removing Cedar during pending load ignores late load result and stale alert without affecting Harbor")
    @MainActor
    func removeAccountDuringPendingLoadAndStaleAlert() async throws {
        let pair = DemoFixtures.makeDemoPair(sameTenant: false)
        let cedarService = DemoChatService(seed: pair.cedar)
        let harborService = DemoChatService(seed: pair.harbor)

        let coordinator = AppCoordinator()
        let cedar = coordinator.addAccount(profile: pair.cedar.profile, service: cedarService)
        let harbor = coordinator.addAccount(profile: pair.harbor.profile, service: harborService)

        await harbor.loadInitial()

        // Capture a valid-looking Cedar alert referencing generation 1 before removal.
        let staleAlert = InAppAlert(
            accountName: cedar.profile.displayName,
            conversationTitle: "#general",
            senderName: "Elena Novak",
            preview: "Stale alert from removed account",
            destination: Destination(
                accountID: cedar.accountID,
                sessionGeneration: cedar.sessionGeneration,
                chatID: ChatID("general")
            ),
            messageKey: MessageKey(accountID: cedar.accountID, chatID: ChatID("general"), messageID: MessageID("stale-1"))
        )

        // Start a suspended load on Cedar.
        await cedarService.suspendNextLoad()
        let loadTask = Task { @MainActor in
            await cedar.loadInitial()
        }
        await cedarService.waitUntilLoadSuspended()

        // Remove Cedar while load is pending.
        coordinator.removeAccount(cedar.accountID)
        #expect(coordinator.workspaces[cedar.accountID] == nil)
        #expect(coordinator.selectedAccountID == harbor.accountID)

        // Release the suspended load result and wait for it to settle.
        await cedarService.resumeSuspendedLoad()
        await loadTask.value

        // Cedar must stay removed and cleared.
        #expect(coordinator.workspaces[cedar.accountID] == nil)
        #expect(cedar.isSignedOut)
        #expect(cedar.conversations.isEmpty)

        // Clicking the old Cedar alert must not fall through to Harbor.
        let harborChatBefore = harbor.selectedChatID
        let opened = coordinator.openAlert(staleAlert)
        #expect(!opened)
        #expect(coordinator.selectedAccountID == harbor.accountID)
        #expect(harbor.selectedChatID == harborChatBefore)
    }

    @Test("Re-signing in the same AccountID rejects events from the previous session generation")
    @MainActor
    func resignInRejectsPreviousGenerationEvents() async throws {
        let pair = DemoFixtures.makeDemoPair(sameTenant: false)
        let service1 = DemoChatService(seed: pair.cedar)
        let coordinator = AppCoordinator()
        let cedar1 = coordinator.addAccount(profile: pair.cedar.profile, service: service1)
        await cedar1.loadInitial()

        let oldGeneration = cedar1.sessionGeneration
        coordinator.removeAccount(pair.cedar.profile.id)

        // Sign the exact same AccountID back in.
        let service2 = DemoChatService(seed: pair.cedar)
        let cedar2 = coordinator.addAccount(profile: pair.cedar.profile, service: service2)
        await cedar2.loadInitial()

        #expect(cedar2.sessionGeneration > oldGeneration)

        let general = ChatID("general")
        let countBefore = cedar2.messages(for: general).count

        // Deliver an event carrying the previous generation.
        let staleEvent = ChatEvent(
            eventID: EventID("evt-old-gen"),
            accountID: cedar2.accountID,
            sessionGeneration: oldGeneration,
            chatID: general,
            payload: .messageReceived(
                ChatMessage(
                    key: MessageKey(accountID: cedar2.accountID, chatID: general, messageID: MessageID("old-gen-msg")),
                    senderName: "Elena Novak",
                    isFromCurrentUser: false,
                    body: "Should be ignored",
                    timestamp: DemoFixtures.baseDate.addingTimeInterval(900)
                )
            )
        )
        await service2.emitRawEvent(staleEvent)
        try await Task.sleep(for: .milliseconds(30))

        #expect(cedar2.messages(for: general).count == countBefore)

        // Deliver an event carrying the new generation — must be accepted.
        _ = await service2.injectIncomingMessage(
            chatID: general,
            messageID: MessageID("new-gen-msg"),
            senderName: "Elena Novak",
            body: "Accepted on new generation",
            eventID: EventID("evt-new-gen"),
            sessionGeneration: cedar2.sessionGeneration
        )
        for _ in 0..<20 where cedar2.messages(for: general).count == countBefore {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(cedar2.messages(for: general).contains(where: { $0.messageID == MessageID("new-gen-msg") }))
    }

    @Test("Making Cedar unavailable keeps Harbor working; reconnecting Cedar preserves Harbor state")
    @MainActor
    func unavailableAccountDoesNotAffectOtherAccountAndReconnectPreservesState() async throws {
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator(sameTenant: false)
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let harbor = try #require(coordinator.orderedWorkspaces.last)
        let cedarService = try #require(services[cedar.accountID])

        // Make Cedar unavailable.
        await cedarService.setUnavailable(
            true,
            reason: "Cedar offline",
            sessionGeneration: cedar.sessionGeneration
        )
        for _ in 0..<20 where cedar.connectionState.isConnected {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(cedar.connectionState == .unavailable("Cedar offline"))

        // Switch to Harbor and verify Harbor keeps working normally.
        coordinator.selectAccount(harbor.accountID)
        harbor.selectConversation(ChatID("grp-ops"))
        harbor.setDraftText("Harbor works while Cedar is offline", for: ChatID("grp-ops"))
        let harborSend = try #require(harbor.sendDraft(for: ChatID("grp-ops")))
        #expect(await harborSend.value)
        #expect(harbor.messages(for: ChatID("grp-ops")).contains(where: { $0.body == "Harbor works while Cedar is offline" }))

        // Keep an unsent draft in Harbor's dm-sara before reconnecting Cedar.
        harbor.setDraftText("Unsent Harbor draft", for: ChatID("dm-sara"))

        // Reconnect Cedar.
        await cedarService.setUnavailable(false, sessionGeneration: cedar.sessionGeneration)
        await cedar.reconnect()

        #expect(cedar.connectionState == .connected)
        #expect(coordinator.selectedAccountID == harbor.accountID)
        #expect(harbor.selectedChatID == ChatID("grp-ops"))
        #expect(harbor.draft(for: ChatID("dm-sara")).text == "Unsent Harbor draft")
    }
}
