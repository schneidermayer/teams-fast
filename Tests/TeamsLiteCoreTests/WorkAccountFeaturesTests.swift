import Foundation
import Testing
import os
@testable import TeamsLiteCore

@Suite("Work account features")
struct WorkAccountFeaturesTests {
    private let profile = AccountProfile(
        id: AccountID("work"), displayName: "Work", userDisplayName: "User", userID: UserID("me"),
        tenantID: TenantID("work-tenant"), tenantName: "Work", badgeTone: .pine
    )

    @Test("Only forced-off native accounts migrate. Explicit preferences survive restore.")
    func preferences() throws {
        let legacy = Data("""
        {"clientID":"\(EntraOAuthConfiguration.microsoftTeamsClientID)","tenantID":"work-tenant",
         "baseURL":"https://graph.microsoft.com/v1.0","usesNativeTeamsChat":true,
         "scopes":["offline_access","https://api.spaces.skype.com/.default"],
         "allowSend":false,"includeMail":false,"includeCalendar":false}
        """.utf8)
        let config = try JSONDecoder().decode(GraphClientConfiguration.self, from: legacy)
        #expect(config.allowSend && config.canSendChannelMessages)
        #expect(config.canEditCalendar && config.canEditMail && config.canSendMail)
        let disabled = EntraOAuthConfiguration().graphConfiguration(
            for: profile, allowSend: false, includeCalendar: false, includeMail: false, includeChannels: false
        )
        let saved = try JSONEncoder().encode(disabled)
        #expect(try JSONDecoder().decode(GraphClientConfiguration.self, from: saved) == disabled)
        #expect(!disabled.allowSend && !disabled.includeChannels && !disabled.includeCalendar && !disabled.includeMail)

        let scopes = EntraOAuthConfiguration.scopes(
            allowSend: true, includeCalendar: true, includeMail: true, includeChannels: true
        )
        #expect(Set(scopes).isSuperset(of: [
            "Chat.Read", "ChatMessage.Send", "Team.ReadBasic.All", "Channel.ReadBasic.All",
            "ChannelMessage.Read.All", "ChannelMessage.Send", "Calendars.ReadWrite", "Mail.ReadWrite", "Mail.Send"
        ]))
        let readOnly = EntraOAuthConfiguration.scopes(allowSend: false, includeChannels: true)
        #expect(readOnly.contains("ChannelMessage.Read.All"))
        #expect(!readOnly.contains("ChannelMessage.Send"))
        #expect(!readOnly.contains("ChatMessage.Send"))
    }

    @Test("Concurrent Graph and native refreshes share rotation but never share access tokens")
    func rotateBothResources() async throws {
        let store = InMemoryCredentialStore()
        try store.save(StoredAccountCredentials(
            accountID: profile.id, tenantID: profile.tenantID, userID: profile.userID, accessToken: "expired",
            refreshToken: "r0", expiresAt: .distantPast
        ))
        let sequence = OSAllocatedUnfairLock(initialState: 0)
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            let form = String(decoding: request.httpBody ?? Data(), as: UTF8.self).removingPercentEncoding ?? ""
            let index = sequence.withLock { number in
                number += 1
                return number
            }
            #expect(form.contains("refresh_token=r\(index - 1)"))
            let token = form.contains("graph.microsoft.com") ? "graph" : "native"
            let payload = """
            {"access_token":"\(token)","refresh_token":"r\(index)","expires_in":3600}
            """
            return (Data(payload.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let session = RefreshingGraphTokenProvider(
            store: store, configuration: EntraOAuthConfiguration(tenantID: profile.tenantID.rawValue),
            oauthClient: EntraOAuthClient(transport: transport)
        )
        let graph = SupplementalGraphTokenProvider(session: session)
        async let nativeToken = session.accessToken(for: profile.id)
        async let calendarToken = graph.accessToken(for: profile.id)
        async let mailToken = graph.accessToken(for: profile.id)
        let tokens = try await [nativeToken, calendarToken, mailToken]
        #expect(tokens == ["native", "graph", "graph"])
        #expect(transport.recordedRequests().count == 2)
        let credentials = try #require(try store.load(for: profile.id))
        #expect(credentials.accessToken == "native")
        #expect(credentials.refreshToken == "r2")
        try store.delete(for: profile.id)
        await #expect(throws: ChatServiceError.self) {
            try await graph.accessToken(for: profile.id)
        }
    }

    @Test("A restored native workspace keeps Graph and chat credentials separate across refresh, send and reaction")
    @MainActor
    func combinedWorkspace() async throws {
        let store = InMemoryCredentialStore()
        let registry = InMemoryAccountRegistryStore()
        let config = EntraOAuthConfiguration().graphConfiguration(
            for: profile, allowSend: true, includeCalendar: true, includeMail: true, includeChannels: true
        )
        try registry.upsert(PersistedAccountRecord(profile: profile, configuration: config))
        try store.save(StoredAccountCredentials(
            accountID: profile.id, tenantID: profile.tenantID, userID: profile.userID,
            accessToken: "primary", refreshToken: "refresh", scopes: config.scopes
        ))
        let denied = OSAllocatedUnfairLock(initialState: false)
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            let auth = request.value(forHTTPHeaderField: "Authorization")
            let skype = request.value(forHTTPHeaderField: "Authentication")
            let json: String
            var status = 200
            switch url.host {
            case "login.microsoftonline.com":
                #expect(auth == nil && skype == nil)
                #expect(url.path == "/work-tenant/oauth2/v2.0/token")
                let form = String(decoding: request.httpBody ?? Data(), as: UTF8.self).removingPercentEncoding ?? ""
                #expect(form.contains("scope=offline_access https://graph.microsoft.com/.default"))
                #expect(!form.contains("skype"))
                #expect(form.contains("refresh_token=refresh"))
                json = #"{"access_token":"graph","refresh_token":"rotated","expires_in":3600}"#
            case "graph.microsoft.com":
                #expect(auth == "Bearer graph" && skype == nil)
                if denied.withLock({ $0 }) {
                    status = 403
                    json = #"{"error":{"code":"AccessDenied"}}"#
                } else {
                    switch url.path {
                    case "/v1.0/users":
                        #expect(url.query?.removingPercentEncoding?.contains("id in ('00000000-0000-0000-0000-000000000001')") == true)
                        json = #"{"value":[{"id":"00000000-0000-0000-0000-000000000001","displayName":"Lin","userPrincipalName":"lin@example.com"}]}"#
                    case "/v1.0/users/00000000-0000-0000-0000-000000000001/photos/64x64/$value":
                        #expect(request.value(forHTTPHeaderField: "Accept") == "image/*")
                        json = "photo"
                    case "/v1.0/me/joinedTeams":
                        json = #"{"value":[{"id":"t","displayName":"Team"}]}"#
                    case "/v1.0/teams/t/channels":
                        json = #"{"value":[{"id":"c","displayName":"General"},{"id":"19:existing@thread.tacv2","displayName":"Native"}]}"#
                    case "/v1.0/me/calendarView":
                        json = #"{"value":[{"id":"e","subject":"Call","start":{"dateTime":"2026-12-17T09:00:00Z"},"end":{"dateTime":"2026-12-17T10:00:00Z"}}]}"#
                    case "/v1.0/me/mailFolders":
                        json = #"{"value":[{"id":"inbox-id","displayName":"Inbox"}]}"#
                    case "/v1.0/me/mailFolders/inbox-id/messages":
                        json = #"{"value":[{"id":"m","subject":"Hello","parentFolderId":"inbox-id"}]}"#
                    case "/v1.0/teams/t/channels/c/messages":
                        #expect(request.httpMethod == "POST")
                        json = #"{"id":"channel-message"}"#
                    default:
                        Issue.record("Unexpected Graph path \(url.path)")
                        throw URLError(.badURL)
                    }
                }
            case "teams.microsoft.com":
                #expect(auth == "Bearer primary" && skype == nil)
                json = #"{"tokens":{"skypeToken":"chat"},"regionGtms":{"chatService":"https://region.teams.microsoft.com"}}"#
            case "region.teams.microsoft.com":
                #expect(auth == "Bearer primary" && skype == "skypetoken=chat")
                switch (request.httpMethod, url.path) {
                case ("GET", "/v1/users/ME/conversations"):
                    json = #"{"conversations":[{"id":"19:group@thread.v2"},{"id":"19:existing@thread.tacv2","threadProperties":{"spaceThreadTopic":"Team"}},{"id":"19:me_00000000-0000-0000-0000-000000000001@unq.gbl.spaces"}]}"#
                case ("GET", "/v1/users/ME/conversations/19:group@thread.v2/messages"):
                    json = #"{"messages":[{"id":"123","content":"Hi","from":"8:orgid:peer","imdisplayname":"Eli"},{"id":"124","content":"Hello","from":"8:orgid:other","imdisplayname":"Jo"}]}"#
                case ("POST", "/v1/users/ME/conversations/19:group@thread.v2/messages"):
                    json = #"{"OriginalArrivalTime":456}"#
                case ("PUT", "/v1/users/ME/conversations/19:group@thread.v2/messages/123/properties"):
                    json = "{}"
                default:
                    Issue.record("Unexpected native path \(url.path)")
                    throw URLError(.badURL)
                }
            default: throw URLError(.badURL)
            }
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }

        let coordinator = AppCoordinator(credentialStore: store, accountRegistry: registry)
        let accounts = coordinator.restorePersistedAccounts(transport: transport, oauthClient: EntraOAuthClient(transport: transport))
        let workspace = try #require(accounts.first)
        #expect(await workspace.profilePhoto(for: profile.userID) == nil)
        #expect(transport.recordedRequests().isEmpty)
        #expect(workspace.needsChannelRefresh)
        await workspace.refresh()
        #expect(!transport.recordedRequests().contains { $0.url?.path.contains("joinedTeams") == true })
        await workspace.loadChannels()
        #expect(!workspace.needsChannelRefresh)
        #expect(workspace.conversation(for: ChatID("19:existing@thread.tacv2"))?.subtitle == "Team")
        #expect(workspace.conversations.map(\.kind) == [.group, .channel, .direct, .channel])
        #expect(workspace.conversations.compactMap(\.teamID) == ["t", "t"])
        let direct = try #require(workspace.conversations.first { $0.kind == .direct })
        #expect(direct.title == "Lin")
        #expect(try await workspace.callRecipients(for: direct.chatID) == ["lin@example.com"])
        let userID = try #require(direct.peerID)
        #expect(workspace.contactID(for: "Lin@Example.com") == userID)
        for _ in 0..<2 { #expect(await workspace.profilePhoto(for: userID) == Data("photo".utf8)) }
        #expect(transport.recordedRequests().filter { $0.url?.lastPathComponent == "$value" }.count == 1)
        #expect(workspace.calendarEvents.isEmpty && workspace.mailFolders.isEmpty)
        await workspace.loadCalendar()
        await workspace.loadMail()
        #expect(workspace.calendarEvents.first?.subject == "Call")
        #expect(workspace.selectedMailMessage?.subject == "Hello")
        #expect(workspace.channelErrorMessage == nil)
        let group = try #require(workspace.selectedChatID)
        #expect(workspace.selectedConversation?.title == "Eli, Jo")
        let channel = try #require(workspace.conversations.first { $0.title == "General" })
        workspace.setDraftText("Post", for: channel.chatID)
        #expect(await workspace.sendDraft(for: channel.chatID)?.value == true)
        workspace.setDraftText("Hi", for: group)
        #expect(await workspace.sendDraft(for: group)?.value == true)
        #expect(await workspace.toggleReaction(emoji: "👍", on: MessageID("123"), in: group)?.value == true)
        #expect(workspace.messages(for: group).first?.hasReaction("👍", from: profile.userID) == true)
        denied.withLock { $0 = true }
        await workspace.refresh()
        #expect(transport.recordedRequests().filter { $0.url?.path.contains("joinedTeams") == true }.count == 1)
        await workspace.loadChannels()
        #expect(workspace.conversation(for: ChatID("19:existing@thread.tacv2"))?.title == "Native")
        #expect(workspace.conversation(for: ChatID("19:existing@thread.tacv2"))?.teamID == "t")
        #expect(workspace.selectedConversation?.title == "Eli, Jo")
        #expect(workspace.connectionState.isConnected)
        #expect(workspace.canSend(in: group))
        await workspace.loadCalendar()
        await workspace.loadMail()
        #expect(workspace.mailErrorMessage != nil && workspace.calendarErrorMessage != nil && workspace.channelErrorMessage != nil)
        #expect(workspace.conversation(for: channel.chatID) != nil)
        #expect(workspace.messages(for: group).first?.reactions.isEmpty == true)
        #expect(transport.recordedRequests().filter { $0.url?.host == "login.microsoftonline.com" }.count == 1)
        let saved = try #require(try store.load(for: profile.id))
        #expect(saved.accessToken == "primary")
        #expect(saved.refreshToken == "rotated")
        #expect(saved.scopes == config.scopes)
    }

    @Test("Teams call links keep addresses intact and reject extra recipients")
    func callURL() throws {
        let tenant = TenantID("11111111-1111-1111-1111-111111111111")
        let link = try #require(TeamsCall.link(to: [" a+b@example.com ", "c@example.com"], video: true, tenant: tenant))
        let query = try #require(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(link.host == "teams.microsoft.com" && link.path == "/l/call/0/0")
        #expect(link.absoluteString.contains("a%2Bb"))
        #expect(query.map(\.value) == ["a+b@example.com,c@example.com", "true", tenant.rawValue])
        for invalid in ["name", "a@example.com,other", "a@example.com;other", "a b@example.com"] {
            #expect(TeamsCall.link(to: [invalid], video: false, tenant: tenant) == nil)
        }
    }
}
