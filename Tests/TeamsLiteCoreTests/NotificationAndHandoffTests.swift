import Foundation
import Testing
@testable import TeamsLiteCore

@Suite("Native Notification Routing, Meeting Handoff, and Credential Store")
struct NotificationAndHandoffTests {
    @Test("DestinationNotificationCodec round-trips full destination and rejects malformed payloads")
    func codecRoundTripAndValidation() {
        let dest = Destination(
            accountID: AccountID("acct-cedar-01"),
            sessionGeneration: SessionGeneration(3),
            chatID: ChatID("general"),
            threadRootMessageID: MessageID("m1"),
            targetMessageID: MessageID("m1-r2")
        )
        let encoded = DestinationNotificationCodec.encode(destination: dest)
        let decoded = DestinationNotificationCodec.decode(from: encoded)
        #expect(decoded == dest)

        // Malformed payloads are rejected cleanly.
        #expect(DestinationNotificationCodec.decode(from: [:]) == nil)
        #expect(DestinationNotificationCodec.decode(from: [
            DestinationNotificationCodec.accountIDKey: "acct-1",
            DestinationNotificationCodec.chatIDKey: "general",
            DestinationNotificationCodec.sessionGenerationKey: "0",
        ]) == nil)
        #expect(DestinationNotificationCodec.decode(from: [
            DestinationNotificationCodec.accountIDKey: "",
            DestinationNotificationCodec.chatIDKey: "general",
            DestinationNotificationCodec.sessionGenerationKey: "1",
        ]) == nil)
    }

    @Test("Notification click routes colliding chat ID to exact account and rejects stale/removed accounts")
    @MainActor
    func notificationPayloadRoutingAndStaleRejection() async throws {
        let (coordinator, _) = AppCoordinator.makeDemoCoordinator(sameTenant: false)
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let harbor = try #require(coordinator.orderedWorkspaces.last)

        coordinator.selectAccount(harbor.accountID)
        harbor.selectConversation(ChatID("general"))

        let cedarPayload = DestinationNotificationCodec.encode(
            destination: Destination(
                accountID: cedar.accountID,
                sessionGeneration: cedar.sessionGeneration,
                chatID: ChatID("general"),
                threadRootMessageID: MessageID("m1"),
                targetMessageID: MessageID("m1-r1")
            )
        )

        #expect(coordinator.handleNotificationPayload(cedarPayload))
        #expect(coordinator.selectedAccountID == cedar.accountID)
        #expect(cedar.selectedChatID == ChatID("general"))
        #expect(coordinator.highlightedMessageKey?.messageID == MessageID("m1-r1"))

        // Remove Cedar -> clicking the same notification payload must be ignored without touching Harbor.
        coordinator.removeAccount(cedar.accountID)
        let harborChatBefore = harbor.selectedChatID
        #expect(!coordinator.handleNotificationPayload(cedarPayload))
        #expect(coordinator.selectedAccountID == harbor.accountID)
        #expect(harbor.selectedChatID == harborChatBefore)
    }

    @Test("MeetingHandoff validates only HTTPS Teams meeting URLs and preserves account identity")
    @MainActor
    func meetingHandoffValidation() async throws {
        let validURL = try #require(MeetingHandoff.extractMeetingURL(
            from: "Join sync here: https://teams.microsoft.com/l/meetup-join/demo-q4-launch-sync."
        ))
        #expect(validURL.absoluteString == "https://teams.microsoft.com/l/meetup-join/demo-q4-launch-sync")

        // Reject unsafe schemes and non-Teams hosts.
        #expect(MeetingHandoff.extractMeetingURL(from: "http://teams.microsoft.com/l/meetup-join/insecure") == nil)
        #expect(MeetingHandoff.extractMeetingURL(from: "javascript:alert(1)") == nil)
        #expect(MeetingHandoff.extractMeetingURL(from: "file:///etc/passwd") == nil)
        #expect(MeetingHandoff.extractMeetingURL(from: "https://example.com/l/meetup-join/fake") == nil)

        let (coordinator, _) = AppCoordinator.makeDemoCoordinator(sameTenant: false)
        await coordinator.loadAll()
        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let general = try #require(cedar.conversation(for: ChatID("general")))

        let request = try #require(coordinator.meetingHandoffRequest(for: validURL, in: general, workspace: cedar))
        #expect(request.accountDisplayName == "Cedar")
        #expect(request.userDisplayName == "Mina Patel")
        #expect(request.tenantName == "Northwind Studio")
    }

    @Test("CredentialStore isolates accounts and removes credentials when account is removed")
    @MainActor
    func credentialStoreCleanupOnAccountRemoval() throws {
        let store = InMemoryCredentialStore()
        let pair = DemoFixtures.makeDemoPair(sameTenant: false)

        try store.save(StoredAccountCredentials(
            accountID: pair.cedar.profile.id,
            tenantID: pair.cedar.profile.tenantID,
            userID: pair.cedar.profile.userID,
            accessToken: "token-cedar",
            scopes: ["Chat.Read"]
        ))
        try store.save(StoredAccountCredentials(
            accountID: pair.harbor.profile.id,
            tenantID: pair.harbor.profile.tenantID,
            userID: pair.harbor.profile.userID,
            accessToken: "token-harbor",
            scopes: ["Chat.Read"]
        ))

        let (coordinator, _) = AppCoordinator.makeCoordinator(
            from: [pair.cedar, pair.harbor],
            credentialStore: store
        )

        coordinator.removeAccount(pair.cedar.profile.id)

        #expect(try store.load(for: pair.cedar.profile.id) == nil)
        #expect(try store.load(for: pair.harbor.profile.id)?.accessToken == "token-harbor")
    }
}
