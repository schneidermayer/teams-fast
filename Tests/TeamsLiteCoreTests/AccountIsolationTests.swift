import Foundation
import Testing
@testable import TeamsLiteCore

@Suite("Account Isolation")
struct AccountIsolationTests {
    @Test("Colliding general/m1 histories stay isolated across accounts", arguments: [true, false])
    @MainActor
    func assertIsolation(sameTenant: Bool) async throws {
        let (coordinator, _) = AppCoordinator.makeDemoCoordinator(sameTenant: sameTenant)
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let harbor = try #require(coordinator.orderedWorkspaces.last)

        #expect(cedar.accountID != harbor.accountID)
        #expect((cedar.profile.tenantID == harbor.profile.tenantID) == sameTenant)

        let general = ChatID("general")
        let m1 = MessageID("m1")

        let cedarM1 = try #require(cedar.messages(for: general).first(where: { $0.messageID == m1 }))
        let harborM1 = try #require(harbor.messages(for: general).first(where: { $0.messageID == m1 }))

        #expect(cedarM1.key != harborM1.key)
        #expect(cedarM1.key.conversationKey != harborM1.key.conversationKey)
        #expect(cedarM1.body != harborM1.body)
        #expect(cedarM1.body.contains("[Cedar]"))
        #expect(harborM1.body.contains("[Harbor]"))

        let harborCountBefore = harbor.messages(for: general).count
        cedar.setDraftText("Cedar-only note in #general", for: general)
        let sendTask = try #require(cedar.sendDraft(for: general))
        let sent = await sendTask.value
        #expect(sent)

        #expect(cedar.messages(for: general).contains(where: { $0.body == "Cedar-only note in #general" }))
        #expect(harbor.messages(for: general).count == harborCountBefore)
        #expect(!harbor.messages(for: general).contains(where: { $0.body == "Cedar-only note in #general" }))
    }
}
