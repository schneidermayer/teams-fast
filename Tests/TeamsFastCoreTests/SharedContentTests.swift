import Foundation
import Testing
@testable import TeamsFastCore

struct SharedContentTests {
    @Test func links() {
        let body = "😀 https://example.org/a?x=1 and www.example.org. mailto:a@example.org"
        let links = SharedContent.links(in: body)
        #expect(links.map { (body as NSString).substring(with: $0.range) } == ["https://example.org/a?x=1", "www.example.org"])
        #expect(SharedContent.links(in: "https://name:secret@example.org").isEmpty)
        #expect(GraphChatService.stripHTML("<img alt='diagram' src='https://example.org/pic'>", chat: true) == "[Image] diagram")
    }

    @Test func messageHandoff() throws {
        let account = AccountID("one")
        let tenant = TenantID(UUID().uuidString)
        let profile = AccountProfile(id: account, displayName: "One", userDisplayName: "Person",
                                     userID: UserID("p"), tenantID: tenant, tenantName: "Example", badgeTone: .pine)
        let key = MessageKey(accountID: account, chatID: ChatID("19:abc@thread.v2"), messageID: MessageID("123"))
        let chat = Conversation(key: key.conversationKey, kind: .group, title: "Test", lastActivityAt: Date())
        let url = try #require(SharedContent.messageURL(key, in: chat, profile: profile))
        #expect(url.host == "teams.microsoft.com")
        #expect(url.path == "/l/message/19:abc@thread.v2/123")
        #expect(url.query?.contains(tenant.rawValue) == true)
        for other in [MessageKey(accountID: AccountID("two"), chatID: key.chatID, messageID: key.messageID),
                      MessageKey(accountID: account, chatID: key.chatID, messageID: MessageID("../123"))] {
            #expect(SharedContent.messageURL(other, in: chat, profile: profile) == nil)
        }
    }
}
