import Foundation
import Testing
@testable import TeamsLiteCore

@Suite("Company Mail Isolation, Actions, Compose, Search, Cache, and Graph Adapter")
struct MailTests {
    @Test("Colliding mail-1 stays isolated across Cedar and Harbor and supports read, flag, archive, move, delete")
    @MainActor
    func mailIsolationAndManagementActions() async throws {
        let (coordinator, _) = AppCoordinator.makeDemoCoordinator()
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let harbor = try #require(coordinator.orderedWorkspaces.last)
        let mail1 = MailMessageID("mail-1")

        let cedarMail = try #require(cedar.mailMessages(in: .inbox).first { $0.messageID == mail1 })
        let harborMail = try #require(harbor.mailMessages(in: .inbox).first { $0.messageID == mail1 })
        #expect(cedarMail.subject.contains("[Cedar]"))
        #expect(harborMail.subject.contains("[Harbor]"))
        #expect(cedar.totalUnreadMailCount == 2)
        #expect(harbor.totalUnreadMailCount == 1)

        // Mark Cedar's mail-1 read -> Cedar unread drops to 1, Harbor stays 1
        let readOK = await cedar.setMailRead(mail1, isRead: true)?.value
        #expect(readOK == true)
        #expect(cedar.totalUnreadMailCount == 1)
        #expect(harbor.totalUnreadMailCount == 1)

        // Toggle flag on Cedar's mail-1
        let wasFlagged = cedarMail.isFlagged
        let flagOK = await cedar.toggleMailFlag(mail1)?.value
        #expect(flagOK == true)
        #expect(cedar.mailMessages(in: .inbox).first { $0.messageID == mail1 }?.isFlagged == !wasFlagged)
        #expect(harbor.mailMessages(in: .inbox).first { $0.messageID == mail1 }?.isFlagged == true)

        // Archive moves mail-1 out of Inbox into Archive
        #expect(await cedar.archiveMail(mail1) == true)
        #expect(!cedar.mailMessages(in: .inbox).contains { $0.messageID == mail1 })
        #expect(cedar.mailMessages(in: .archive).contains { $0.messageID == mail1 })
        #expect(harbor.mailMessages(in: .inbox).contains { $0.messageID == mail1 })

        // Delete removes only Cedar's mail-1
        #expect(await cedar.deleteMail(mail1) == true)
        #expect(!cedar.mailMessages(in: .archive).contains { $0.messageID == mail1 })
        #expect(harbor.mailMessages(in: .inbox).contains { $0.messageID == mail1 })
    }

    @Test("Composing, replying, forwarding, and searching company mail across workspaces")
    @MainActor
    func composeSearchAndOpenMail() async throws {
        let (coordinator, _) = AppCoordinator.makeDemoCoordinator()
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let harbor = try #require(coordinator.orderedWorkspaces.last)

        let invalidDraft = MailComposeDraft(to: "not-an-email", subject: "Hi", body: "Test")
        #expect(!invalidDraft.canSend)

        let draft = MailComposeDraft(
            to: "elena@northwind.example, mei@northwind.example",
            cc: "tariq@northwind.example",
            subject: "Q4 Sign-off Confirmed",
            body: "Approved from teams-lite."
        )
        #expect(draft.canSend)
        let sent = try #require(await cedar.sendMail(draft))
        #expect(cedar.mailMessages(in: .sent).contains { $0.messageID == sent.messageID })
        #expect(!harbor.mailMessages(in: .sent).contains { $0.messageID == sent.messageID })

        // Reply & forward builders
        let inboxMsg = try #require(cedar.mailMessages(in: .inbox).first)
        let replyDraft = MailComposeDraft.reply(to: inboxMsg, replyAll: true, currentUserEmail: "mina@northwind.example")
        #expect(replyDraft.subject.hasPrefix("Re:"))
        #expect(replyDraft.replyToMessageID == inboxMsg.messageID)

        let fwdDraft = MailComposeDraft.forward(inboxMsg)
        #expect(fwdDraft.subject.hasPrefix("Fwd:"))
        #expect(fwdDraft.replyToMessageID == nil)

        // Search isolated vs all workspaces
        let currentHits = coordinator.searchMail(matching: "Sensor Bay", scope: .currentWorkspace)
        #expect(currentHits.isEmpty)

        let allHits = coordinator.searchMail(matching: "Sensor Bay", scope: .allWorkspaces)
        #expect(allHits.count == 1)
        let harborHit = try #require(allHits.first)
        #expect(harborHit.accountID == harbor.accountID)

        // Open mail routes to Harbor Mail section
        #expect(coordinator.openMail(
            accountID: harborHit.accountID,
            sessionGeneration: harborHit.sessionGeneration,
            folderID: harborHit.folderID,
            messageID: harborHit.messageID
        ))
        #expect(coordinator.selectedAccountID == harbor.accountID)
        #expect(harbor.activeSection == .mail)
        #expect(harbor.selectedMailID == harborHit.messageID)
    }

    @Test("Graph Mail endpoints parse folders/messages, strip HTML, mutate, send, and enforce read-only")
    func graphMailEndpointsAndScopes() async throws {
        let store = InMemoryCredentialStore()
        let profile = AccountProfile(
            id: AccountID("acct-gmail"),
            displayName: "Contoso",
            userDisplayName: "Mina Patel",
            userID: UserID("u-mina"),
            tenantID: TenantID("t-c"),
            tenantName: "Contoso",
            badgeTone: .cobalt
        )
        try store.save(StoredAccountCredentials(
            accountID: profile.id,
            tenantID: profile.tenantID,
            userID: profile.userID,
            accessToken: "tok-mail"
        ))

        let mailJSON = """
        {
          "id": "gm-100",
          "parentFolderId": "inbox",
          "subject": "Quarterly Budget",
          "from": { "emailAddress": { "name": "CFO Office", "address": "cfo@contoso.example" } },
          "toRecipients": [{ "emailAddress": { "name": "Mina", "address": "mina@contoso.example" } }],
          "receivedDateTime": "2026-12-14T08:00:00Z",
          "bodyPreview": "Please review Q1 budget",
          "body": { "contentType": "html", "content": "<p>Please review <b>Q1 budget</b>.</p>" },
          "isRead": false,
          "flag": { "flagStatus": "notFlagged" },
          "hasAttachments": true,
          "importance": "high"
        }
        """

        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            let method = request.httpMethod ?? "GET"
            if url.path.hasSuffix("/me/mailFolders") {
                let json = """
                { "value": [{ "id": "inbox", "displayName": "Inbox", "unreadItemCount": 1, "totalItemCount": 4 }] }
                """
                return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            } else if url.path.contains("/mailFolders/") && url.path.hasSuffix("/messages") {
                return (Data("{\"value\":[\(mailJSON)]}".utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            } else if url.path.hasSuffix("/sendMail") || url.path.hasSuffix("/reply") {
                #expect(method == "POST")
                return (Data(), HTTPURLResponse(url: url, statusCode: 202, httpVersion: nil, headerFields: nil)!)
            } else if method == "DELETE" {
                return (Data(), HTTPURLResponse(url: url, statusCode: 204, httpVersion: nil, headerFields: nil)!)
            } else {
                return (Data(mailJSON.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        }

        let chatOnly = GraphChatService(
            profile: profile,
            configuration: GraphClientConfiguration(clientID: "c", tenantID: "t-c", scopes: ["Chat.Read"], allowSend: false),
            tokenProvider: CredentialStoreTokenProvider(store: store),
            transport: transport
        )
        #expect(!chatOnly.supportsMail)

        let readOnlyMail = GraphChatService(
            profile: profile,
            configuration: GraphClientConfiguration(clientID: "c", tenantID: "t-c", scopes: ["Chat.Read", "Mail.Read"], allowSend: false),
            tokenProvider: CredentialStoreTokenProvider(store: store),
            transport: transport
        )
        #expect(readOnlyMail.supportsMail)
        let folders = try await readOnlyMail.listMailFolders(accountID: profile.id, sessionGeneration: SessionGeneration(1))
        #expect(folders.first?.kind == .inbox)
        let messages = try await readOnlyMail.listMailMessages(accountID: profile.id, sessionGeneration: SessionGeneration(1), folderID: .inbox, limit: 20)
        #expect(messages.first?.bodyText == "Please review Q1 budget.")
        #expect(messages.first?.importance == .high)

        await #expect(throws: ChatServiceError.self) {
            _ = try await readOnlyMail.sendMail(SendMailCommand(accountID: profile.id, sessionGeneration: SessionGeneration(1), to: ["a@b.com"], subject: "Blocked", body: "Nope"))
        }

        let writableMail = GraphChatService(
            profile: profile,
            configuration: GraphClientConfiguration(clientID: "c", tenantID: "t-c", scopes: ["Chat.Read", "Mail.ReadWrite", "Mail.Send"], allowSend: true),
            tokenProvider: CredentialStoreTokenProvider(store: store),
            transport: transport
        )
        _ = try await writableMail.setMailRead(accountID: profile.id, sessionGeneration: SessionGeneration(1), messageID: MailMessageID("gm-100"), isRead: true)
        _ = try await writableMail.setMailFlagged(accountID: profile.id, sessionGeneration: SessionGeneration(1), messageID: MailMessageID("gm-100"), isFlagged: true)
        _ = try await writableMail.moveMailMessage(accountID: profile.id, sessionGeneration: SessionGeneration(1), messageID: MailMessageID("gm-100"), toFolderID: .archive)
        _ = try await writableMail.sendMail(SendMailCommand(accountID: profile.id, sessionGeneration: SessionGeneration(1), to: ["cfo@contoso.example"], subject: "Approved", body: "Looks good"))
        _ = try await writableMail.sendMail(SendMailCommand(accountID: profile.id, sessionGeneration: SessionGeneration(1), to: ["cfo@contoso.example"], subject: "Re: Quarterly Budget", body: "Reply body", replyToMessageID: MailMessageID("gm-100")))
        try await writableMail.deleteMailMessage(accountID: profile.id, sessionGeneration: SessionGeneration(1), messageID: MailMessageID("gm-100"))
    }

    @Test("Live mail uses localized folders, preserves server counts, and sends the displayed reply recipients")
    @MainActor
    func graphWorkspaceMail() async throws {
        let profile = DemoFixtures.makeDemoPair().cedar.profile
        let coordinator = AppCoordinator(credentialStore: InMemoryCredentialStore())
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            let json: String
            switch url.lastPathComponent {
            case "mailFolders":
                json = """
                {"value":[
                    {"id":"B","displayName":"Gesendete Elemente"},
                    {"id":"A","displayName":"Posteingang","totalItemCount":215,"unreadItemCount":85},
                    {"id":"C","displayName":"Archiv"}
                ]}
                """
            case "inbox": json = #"{"id":"A"}"#
            case "sentitems": json = #"{"id":"B"}"#
            case "archive": json = #"{"id":"C"}"#
            case "messages":
                #expect(url.path.hasSuffix("/mailFolders/A/messages"))
                json = """
                {"value":[{
                    "id":"m","parentFolderId":"A","subject":"Review",
                    "from":{"emailAddress":{"address":"sender@example.com"}},
                    "replyTo":[{"emailAddress":{"address":"replies@example.com"}}],
                    "ccRecipients":[{"emailAddress":{"address":"cc@example.com"}}],"isRead":false
                }]}
                """
            case "m":
                #expect(request.httpMethod == "PATCH")
                json = #"{"id":"m","isRead":true}"#
            case "reply":
                let body = try #require(request.httpBody)
                let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
                let message = try #require(payload["message"] as? [String: Any])
                #expect((message["body"] as? [String: String])?["content"] == "Edited")
                let to = message["toRecipients"] as? [[String: [String: String]]]
                let cc = message["ccRecipients"] as? [[String: [String: String]]]
                #expect(to?.first?["emailAddress"]?["address"] == "replies@example.com")
                #expect(cc?.first?["emailAddress"]?["address"] == "cc@example.com")
                return (Data(), HTTPURLResponse(url: url, statusCode: 202, httpVersion: nil, headerFields: nil)!)
            default: throw URLError(.badURL)
            }
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let workspace = try coordinator.connectGraphAccount(
            profile: profile,
            configuration: GraphClientConfiguration(
                clientID: "c", tenantID: profile.tenantID.rawValue, scopes: ["Mail.ReadWrite", "Mail.Send"], allowSend: true
            ),
            credentials: StoredAccountCredentials(
                accountID: profile.id, tenantID: profile.tenantID, userID: profile.userID, accessToken: "token"
            ), transport: transport
        )
        await workspace.loadMail()
        #expect(workspace.selectedMailFolderID == MailFolderID("A"))
        #expect(workspace.selectedMailFolder?.totalCount == 215)
        #expect(workspace.totalUnreadMailCount == 85)
        let message = try #require(workspace.selectedMailMessage)
        #expect(await workspace.setMailRead(message.messageID, isRead: true)?.value == true)
        #expect(workspace.totalUnreadMailCount == 84)
        let current = try #require(workspace.selectedMailMessage)
        var draft = MailComposeDraft.reply(to: current, replyAll: true)
        draft.body = "Edited"
        #expect(await workspace.sendMail(draft) != nil)
        #expect(workspace.mailByFolder[MailFolderID("B")] == nil)
    }

    @Test("Denied mail and calendar reads are isolated from chat and sending requires its own grant")
    @MainActor
    func deniedOptionalPermissions() async throws {
        let profile = DemoFixtures.makeDemoPair().cedar.profile
        let coordinator = AppCoordinator(credentialStore: InMemoryCredentialStore())
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            #expect(request.httpMethod == "GET")
            let status = url.lastPathComponent == "chats" ? 200 : 403
            return (Data(#"{"value":[]}"#.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        let workspace = try coordinator.connectGraphAccount(
            profile: profile,
            configuration: GraphClientConfiguration(
                clientID: "c", tenantID: profile.tenantID.rawValue,
                scopes: ["Chat.ReadWrite", "Mail.ReadWrite", "Calendars.Read"], allowSend: true
            ),
            credentials: StoredAccountCredentials(
                accountID: profile.id, tenantID: profile.tenantID, userID: profile.userID, accessToken: "token"
            ), transport: transport
        )
        await workspace.loadInitial()
        #expect(workspace.connectionState.isConnected)
        #expect(workspace.calendarErrorMessage?.contains("403") == true)
        #expect(workspace.mailErrorMessage?.contains("403") == true)
        #expect(workspace.canEditMail)
        #expect(!workspace.canSendMail)
        #expect(!workspace.canEditCalendar)
        #expect(await workspace.sendMail(MailComposeDraft(to: "to@example.com", subject: "Blocked")) == nil)
    }

    @Test("Mail persists in per-account cache and is removed cleanly on account removal")
    @MainActor
    func mailCachePersistenceAndCleanup() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cache = FileAccountCacheStore(baseDirectory: tempDir, now: { DemoFixtures.baseDate })
        let (coordinator, _) = AppCoordinator.makeDemoCoordinator(cacheStore: cache)
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let cached = try #require(try cache.load(for: cedar.accountID, expectedGeneration: cedar.sessionGeneration))
        #expect(!cached.mailFolders.isEmpty)
        #expect(!(cached.mailByFolder[.inbox] ?? []).isEmpty)

        coordinator.removeAccount(cedar.accountID)
        #expect(try cache.load(for: cedar.accountID, expectedGeneration: cedar.sessionGeneration) == nil)
    }
}
