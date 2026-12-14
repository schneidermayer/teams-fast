import Foundation
import Testing
@testable import TeamsLiteCore

@Suite("Send Lifecycle Across Account Switches")
struct SendLifecycleTests {
    @Test("In-flight send started in Cedar finishes in Cedar after immediate switch to Harbor")
    @MainActor
    func inFlightSendSucceedsInOriginalAccountAfterSwitch() async throws {
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator(sameTenant: false)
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

        // Switch immediately to Harbor while Cedar's send is still in flight.
        coordinator.selectAccount(harbor.accountID)
        harbor.selectConversation(ChatID("general"))
        #expect(coordinator.selectedAccountID == harbor.accountID)

        // Release Cedar's send.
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

    @Test("Failed in-flight send restores Cedar draft when no newer edit exists")
    @MainActor
    func failedSendRestoresDraftWithoutAffectingHarbor() async throws {
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator(sameTenant: false)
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

        // Switch immediately to Harbor.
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
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator(sameTenant: false)
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let cedarService = try #require(services[cedar.accountID])

        let chat = ChatID("dm-elena")
        cedar.setDraftText("Original message that fails", for: chat)

        await cedarService.suspendNextSend()
        await cedarService.setFailNextSendOnce(reason: "Simulated timeout")

        let sendTask = try #require(cedar.sendDraft(for: chat))
        await cedarService.waitUntilSendSuspended()

        // User starts typing a newer edit in the same chat before the earlier send fails.
        cedar.setDraftText("Newer edit in progress", for: chat)

        await cedarService.resumeSuspendedSend()
        let succeeded = await sendTask.value
        #expect(!succeeded)

        #expect(cedar.draft(for: chat).text == "Newer edit in progress")
        #expect(cedar.lastErrorMessage != nil)
    }
}
