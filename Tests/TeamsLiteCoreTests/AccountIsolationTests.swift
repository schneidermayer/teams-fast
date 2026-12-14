import Foundation
import Testing
@testable import TeamsLiteCore

@Suite("Account Isolation")
struct AccountIsolationTests {
    @Test("Same-tenant accounts with colliding general/m1 keep histories and sends isolated")
    @MainActor
    func sameTenantIsolation() async throws {
        try await assertIsolation(sameTenant: true)
    }

    @Test("Different-tenant accounts with colliding general/m1 keep histories and sends isolated")
    @MainActor
    func differentTenantIsolation() async throws {
        try await assertIsolation(sameTenant: false)
    }

    @MainActor
    private func assertIsolation(sameTenant: Bool) async throws {
        let (coordinator, _) = AppCoordinator.makeDemoCoordinator(sameTenant: sameTenant)
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let harbor = try #require(coordinator.orderedWorkspaces.last)

        #expect(cedar.accountID != harbor.accountID)
        if sameTenant {
            #expect(cedar.profile.tenantID == harbor.profile.tenantID)
        } else {
            #expect(cedar.profile.tenantID != harbor.profile.tenantID)
        }

        let general = ChatID("general")
        let m1 = MessageID("m1")

        let cedarM1 = try #require(cedar.messages(for: general).first(where: { $0.messageID == m1 }))
        let harborM1 = try #require(harbor.messages(for: general).first(where: { $0.messageID == m1 }))

        #expect(cedarM1.key != harborM1.key)
        #expect(cedarM1.key.conversationKey != harborM1.key.conversationKey)
        #expect(cedarM1.body != harborM1.body)
        #expect(cedarM1.body.contains("[Cedar]"))
        #expect(harborM1.body.contains("[Harbor]"))

        // Sending in Cedar's #general must never mutate Harbor's #general.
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
