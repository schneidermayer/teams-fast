import Foundation
import Testing
@testable import TeamsLiteCore

@Suite("Send Lifecycle Across Account Switches")
struct SendLifecycleTests {
    @Test("In-flight send started in Cedar finishes in Cedar after immediate switch to Harbor")
    @MainActor
    func inFlightSendSucceedsInOriginalAccountAfterSwitch() async throws {
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator()
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let harbor = try #require(coordinator.orderedWorkspaces.last)
        let cedarService = try #require(services[cedar.accountID])

        let cedarGeneral = ChatID("general")
        cedar.selectConversation(cedarGeneral)
        cedar.setDraftText("Async message meant only for Cedar", for: cedarGeneral)

        await cedarService.suspendNextSend()
        let sendTask = try #require(cedar.sendDraft(for: cedarGeneral))
        await cedarService.waitUntilSendSuspended()

        coordinator.selectAccount(harbor.accountID)
        harbor.selectConversation(ChatID("general"))
        #expect(coordinator.selectedAccountID == harbor.accountID)

        await cedarService.resumeSuspendedSend()
        let succeeded = await sendTask.value
        #expect(succeeded)

        let matchingInCedar = cedar.messages(for: cedarGeneral).filter {
            $0.body == "Async message meant only for Cedar"
        }
        #expect(matchingInCedar.count == 1)
        #expect(harbor.messages(for: ChatID("general")).allSatisfy {
            $0.body != "Async message meant only for Cedar"
        })
        #expect(coordinator.selectedAccountID == harbor.accountID)
    }

    @Test("Removing an account cancels its suspended send")
    @MainActor
    func removeAccountCancelsSend() async throws {
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator()
        await coordinator.loadAll()
        let cedar = try #require(coordinator.selectedWorkspace)
        let service = try #require(services[cedar.accountID])
        let chat = try #require(cedar.selectedChatID)
        cedar.setDraftText("Cancelled", for: chat)
        await service.suspendNextSend()
        let send = try #require(cedar.sendDraft(for: chat))
        await service.waitUntilSendSuspended()

        coordinator.removeAccount(cedar.accountID)
        await service.resumeSuspendedSend()
        #expect(send.isCancelled)
        #expect(!(await send.value))
        #expect(cedar.pendingSends.isEmpty)
        #expect(cedar.messages(for: chat).isEmpty)
    }

    @Test("Cancelling a send keeps its draft and clears pending state")
    @MainActor
    func cancelledSendRestoresThreadDraft() async throws {
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator()
        await coordinator.loadAll()
        let cedar = try #require(coordinator.selectedWorkspace)
        let service = try #require(services[cedar.accountID])
        let chat = ChatID("general")
        cedar.setReplyingTo(MessageID("m1"), for: chat)
        cedar.setDraftText("Try again", for: chat)
        let draft = cedar.draft(for: chat)
        await service.suspendNextSend()
        let send = try #require(cedar.sendDraft(for: chat))
        await service.waitUntilSendSuspended()

        send.cancel()
        await service.resumeSuspendedSend()
        #expect(!(await send.value))
        #expect(cedar.pendingSends.isEmpty)
        #expect(cedar.draft(for: chat) == draft)
        #expect(cedar.selectedThreadRootIDByChat[chat] == draft.replyingToMessageID)
    }

    @Test("Failed in-flight send restores Cedar draft when no newer edit exists")
    @MainActor
    func failedSendRestoresDraftWithoutAffectingHarbor() async throws {
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator()
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let harbor = try #require(coordinator.orderedWorkspaces.last)
        let cedarService = try #require(services[cedar.accountID])

        let chat = ChatID("dm-elena")
        cedar.setDraftText("Message that will fail", for: chat)

        await cedarService.suspendNextSend()
        await cedarService.setFailNextSendOnce(reason: "Offline test failure")

        let sendTask = try #require(cedar.sendDraft(for: chat))
        await cedarService.waitUntilSendSuspended()
        #expect(cedar.draft(for: chat).isEmpty)

        coordinator.selectAccount(harbor.accountID)
        await cedarService.resumeSuspendedSend()

        let succeeded = await sendTask.value
        #expect(!succeeded)
        #expect(cedar.draft(for: chat).text == "Message that will fail")
        #expect(harbor.draft(for: ChatID("dm-sara")).isEmpty)
        #expect(harbor.draft(for: chat).isEmpty)
    }

    @Test("Failed in-flight send does NOT overwrite newer edits typed in Cedar")
    @MainActor
    func failedSendPreservesNewerEdits() async throws {
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator()
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let cedarService = try #require(services[cedar.accountID])

        let chat = ChatID("dm-elena")
        cedar.setDraftText("Original message that fails", for: chat)

        await cedarService.suspendNextSend()
        await cedarService.setFailNextSendOnce(reason: "Simulated timeout")

        let sendTask = try #require(cedar.sendDraft(for: chat))
        await cedarService.waitUntilSendSuspended()

        cedar.setDraftText("Newer edit in progress", for: chat)

        await cedarService.resumeSuspendedSend()
        let succeeded = await sendTask.value
        #expect(!succeeded)

        #expect(cedar.draft(for: chat).text == "Newer edit in progress")
        #expect(cedar.lastErrorMessage != nil)
    }
}
