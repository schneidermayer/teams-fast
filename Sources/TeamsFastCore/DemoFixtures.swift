import Foundation

public struct AccountSeed: Equatable, Sendable {
    public let profile: AccountProfile
    public let conversations: [Conversation]
    public let messagesByChat: [ChatID: [ChatMessage]]
    public let calendarEvents: [CalendarEvent]
    public let mailFolders: [MailFolder]
    public let mailMessages: [MailMessage]
    public let presence: [UserID: UserPresence]

    public init(
        profile: AccountProfile,
        conversations: [Conversation],
        messagesByChat: [ChatID: [ChatMessage]],
        calendarEvents: [CalendarEvent] = [],
        mailFolders: [MailFolder] = [],
        mailMessages: [MailMessage] = [],
        presence: [UserID: UserPresence] = [:]
    ) {
        self.profile = profile
        self.conversations = conversations
        self.messagesByChat = messagesByChat
        self.calendarEvents = calendarEvents
        self.mailFolders = mailFolders
        self.mailMessages = mailMessages
        self.presence = presence
    }
}

public enum DemoFixtures {
    public static let baseDate = Date(timeIntervalSince1970: 1_797_238_800)

    public static func makeDemoPair(sameTenant: Bool = false) -> (cedar: AccountSeed, harbor: AccountSeed) {
        let cedarID = AccountID("acct-cedar-01")
        let harborID = AccountID("acct-harbor-02")

        let cedarProfile = AccountProfile(
            id: cedarID,
            displayName: "Cedar",
            userDisplayName: "Mina Patel",
            userEmail: "mina@northwind.example",
            userID: UserID("user-mina"),
            tenantID: TenantID("tenant-northwind"),
            tenantName: "Northwind Studio",
            badgeTone: .pine
        )

        let harborProfile = AccountProfile(
            id: harborID,
            displayName: "Harbor",
            userDisplayName: "Jonas Lind",
            userEmail: "jonas@harborlabs.example",
            userID: UserID("user-jonas"),
            tenantID: sameTenant ? TenantID("tenant-northwind") : TenantID("tenant-harbor"),
            tenantName: sameTenant ? "Northwind Studio" : "Harbor Labs",
            badgeTone: .cobalt
        )

        return (
            cedar: makeCedarSeed(profile: cedarProfile),
            harbor: makeHarborSeed(profile: harborProfile)
        )
    }

    public static func makeBenchmarkPair(
        conversationsPerAccount: Int = 24,
        messagesPerConversation: Int = 120
    ) -> (cedar: AccountSeed, harbor: AccountSeed) {
        let seeds = makeBenchmarkSeeds(single: false, conversationsPerAccount: conversationsPerAccount,
                                       messagesPerConversation: messagesPerConversation)
        return (seeds[0], seeds[1])
    }

    public static func makeBenchmarkSeeds(
        single: Bool, conversationsPerAccount: Int = 24, messagesPerConversation: Int = 120
    ) -> [AccountSeed] {
        let cedarProfile = AccountProfile(
            id: AccountID("acct-bench-cedar"),
            displayName: "Cedar",
            userDisplayName: "Mina Patel",
            userEmail: "mina@northwind.example",
            userID: UserID("user-mina"),
            tenantID: TenantID("tenant-northwind"),
            tenantName: "Northwind Studio",
            badgeTone: .pine
        )
        let harborProfile = AccountProfile(
            id: AccountID("acct-bench-harbor"),
            displayName: "Harbor",
            userDisplayName: "Jonas Lind",
            userEmail: "jonas@harborlabs.example",
            userID: UserID("user-jonas"),
            tenantID: TenantID("tenant-harbor"),
            tenantName: "Harbor Labs",
            badgeTone: .cobalt
        )

        return [cedarProfile, harborProfile].prefix(single ? 1 : 2).map {
            makeSyntheticSeed(profile: $0, conversationCount: conversationsPerAccount,
                              messagesPerConversation: messagesPerConversation)
        }
    }

    private static func makeCedarSeed(profile: AccountProfile) -> AccountSeed {
        let accountID = profile.id
        let dmElena = ChatID("dm-elena")
        let grpRelease = ChatID("grp-release")
        let sync = ChatID("meeting_weekly-sync")
        let chGeneral = ChatID("general")
        let chDesign = ChatID("design-crit")

        let elenaMessages: [ChatMessage] = [
            msg(accountID, dmElena, "e1", "Elena Novak", false,
                "Morning Mina! Do we have a room for the launch rehearsal?",
                offsetMinutes: -92),
            msg(accountID, dmElena, "e2", profile.userDisplayName, true,
                "I booked Studio B for 11. We can use the big screen there.",
                offsetMinutes: -86,
                reactions: [
                    MessageReaction(emoji: "🚀", reactors: [ReactionReactor(userID: UserID("user-elena"), displayName: "Elena Novak")]),
                ]),
            msg(accountID, dmElena, "e3", "Elena Novak", false,
                "Perfect. I pinned the checklist in #general. Can you walk us through the new calendar?",
                offsetMinutes: -45),
            msg(accountID, dmElena, "e4", profile.userDisplayName, true,
                "Sure. I’ll show the work week and how to join a meeting.",
                offsetMinutes: -41),
            msg(accountID, dmElena, "e5", "Elena Novak", false,
                "Thanks! Could you bring the display adapter too?",
                offsetMinutes: -12),
        ]

        let releaseMessages: [ChatMessage] = [
            msg(accountID, grpRelease, "r1", "Tariq Haddad", false,
                "The Mac build is ready to try.",
                offsetMinutes: -140),
            msg(accountID, grpRelease, "r2", "Mei Chen", false,
                "I checked the new calendar on my laptop. Looks good.",
                offsetMinutes: -122),
            msg(accountID, grpRelease, "r3", profile.userDisplayName, true,
                "Thanks, Mei. I’ll update the release notes.",
                offsetMinutes: -115),
            msg(accountID, grpRelease, "r4", "Elena Novak", false,
                "I’ll send the build to the pilot group after lunch.",
                offsetMinutes: -50),
        ]

        let generalMessages: [ChatMessage] = [
            msg(accountID, chGeneral, "m1", "Elena Novak", false,
                "[Cedar] Launch rehearsal at 11 in Studio B. Join remotely here\nhttps://teams.microsoft.com/l/meetup-join/demo-q4-launch-sync",
                offsetMinutes: -180,
                reactions: [
                    MessageReaction(
                        emoji: "👍",
                        reactors: [
                            ReactionReactor(userID: UserID("user-tariq"), displayName: "Tariq Haddad"),
                            ReactionReactor(userID: profile.userID, displayName: profile.userDisplayName),
                        ]
                    ),
                    MessageReaction(
                        emoji: "🎉",
                        reactors: [
                            ReactionReactor(userID: UserID("user-mei"), displayName: "Mei Chen"),
                        ]
                    ),
                ]),
            msg(accountID, chGeneral, "m1-r1", "Tariq Haddad", false,
                "I’ll cover keyboard shortcuts and Escape focus restore.",
                offsetMinutes: -165, parent: MessageID("m1")),
            msg(accountID, chGeneral, "m1-r2", "Mei Chen", false,
                "@Mina Patel, can we include the new calendar in the demo?",
                offsetMinutes: -152, parent: MessageID("m1"),
                mentions: [Mention(userID: profile.userID, displayName: profile.userDisplayName)]),
            msg(accountID, chGeneral, "m1-r3", profile.userDisplayName, true,
                "Yes, I’ll show it right after the shortcuts.",
                offsetMinutes: -130, parent: MessageID("m1")),
            msg(accountID, chGeneral, "m2", "Mei Chen", false,
                "Who can take notes for the design team?",
                offsetMinutes: -60),
            msg(accountID, chGeneral, "m2-r1", "Tariq Haddad", false,
                "I can. I’ll post them here afterwards.",
                offsetMinutes: -48, parent: MessageID("m2")),
        ]

        let designMessages: [ChatMessage] = [
            msg(accountID, chDesign, "d1", "Mei Chen", false,
                "The new sidebar mockups are ready for review.",
                offsetMinutes: -210),
            msg(accountID, chDesign, "d1-r1", "Elena Novak", false,
                "The draft label is much easier to spot now.",
                offsetMinutes: -190, parent: MessageID("d1")),
        ]

        let conversations: [Conversation] = [
            Conversation(
                key: ConversationKey(accountID: accountID, chatID: dmElena),
                kind: .direct,
                title: "Elena Novak",
                subtitle: "Staff Engineer",
                participants: ["Elena Novak", profile.userDisplayName],
                lastActivityAt: baseDate.addingTimeInterval(-12 * 60),
                unreadCount: 0,
                lastReadMessageID: MessageID("e5"),
                peerID: UserID("user-elena")
            ),
            Conversation(
                key: ConversationKey(accountID: accountID, chatID: grpRelease),
                kind: .group,
                title: "Release Triage",
                subtitle: "Elena, Tariq, Mei, Mina",
                participants: ["Elena Novak", "Tariq Haddad", "Mei Chen", profile.userDisplayName],
                lastActivityAt: baseDate.addingTimeInterval(-50 * 60),
                unreadCount: 1,
                lastReadMessageID: MessageID("r3")
            ),
            Conversation(
                key: ConversationKey(accountID: accountID, chatID: sync),
                kind: .group,
                title: "Weekly Engineering Sync",
                subtitle: "Meeting chat",
                participants: ["Elena Novak", "Mei Chen", profile.userDisplayName],
                lastActivityAt: baseDate.addingTimeInterval(-32 * 60)
            ),
            Conversation(
                key: ConversationKey(accountID: accountID, chatID: chGeneral),
                kind: .channel,
                title: "#general",
                subtitle: "Product Engineering",
                participants: ["Elena Novak", "Tariq Haddad", "Mei Chen", profile.userDisplayName],
                lastActivityAt: baseDate.addingTimeInterval(-48 * 60),
                unreadCount: 2,
                lastReadMessageID: MessageID("m1-r3")
            ),
            Conversation(
                key: ConversationKey(accountID: accountID, chatID: chDesign),
                kind: .channel,
                title: "#design-crit",
                subtitle: "Product Engineering",
                participants: ["Mei Chen", "Elena Novak", profile.userDisplayName],
                lastActivityAt: baseDate.addingTimeInterval(-190 * 60),
                unreadCount: 0,
                lastReadMessageID: MessageID("d1-r1")
            ),
        ]

        return AccountSeed(
            profile: profile,
            conversations: conversations,
            messagesByChat: [
                dmElena: elenaMessages,
                grpRelease: releaseMessages,
                sync: [msg(accountID, sync, "s1", "Mei Chen", false,
                           "Can we start with the launch checklist today?", offsetMinutes: -32)],
                chGeneral: generalMessages,
                chDesign: designMessages,
            ],
            calendarEvents: makeCedarCalendar(profile: profile),
            mailFolders: makeDefaultMailFolders(accountID: accountID),
            mailMessages: makeCedarMail(profile: profile),
            presence: [profile.userID: .available, UserID("user-elena"): .available]
        )
    }

    private static func makeHarborSeed(profile: AccountProfile) -> AccountSeed {
        let accountID = profile.id
        let dmSara = ChatID("dm-sara")
        let grpOps = ChatID("grp-ops")
        let chGeneral = ChatID("general")

        let saraMessages: [ChatMessage] = [
            msg(accountID, dmSara, "s1", "Sara Al-Mansoor", false,
                "Hi Jonas, did the telemetry archive finish syncing to the staging bucket?",
                offsetMinutes: -75),
            msg(accountID, dmSara, "s2", profile.userDisplayName, true,
                "Finished two minutes ago — all checksums matched.",
                offsetMinutes: -68),
            msg(accountID, dmSara, "s3", "Sara Al-Mansoor", false,
                "Perfect. I posted the dock shift schedule in #general.",
                offsetMinutes: -30),
            msg(accountID, dmSara, "s4", profile.userDisplayName, true,
                "Got it, keeping an eye on #general from Harbor.",
                offsetMinutes: -18),
        ]

        let opsMessages: [ChatMessage] = [
            msg(accountID, grpOps, "o1", "Lukas Weber", false,
                "Harbor shift rotation for next week is finalized.",
                offsetMinutes: -160),
            msg(accountID, grpOps, "o2", "Sara Al-Mansoor", false,
                "Thanks Lukas — I updated the on-call roster.",
                offsetMinutes: -135),
            msg(accountID, grpOps, "o3", profile.userDisplayName, true,
                "Looks good on my end.",
                offsetMinutes: -100),
        ]

        let generalMessages: [ChatMessage] = [
            msg(accountID, chGeneral, "m1", "Sara Al-Mansoor", false,
                "[Harbor] Dock shift handoff and telemetry check for Harbor #general.",
                offsetMinutes: -170,
                reactions: [
                    MessageReaction(emoji: "👀", reactors: [ReactionReactor(userID: UserID("user-lukas"), displayName: "Lukas Weber")]),
                ]),
            msg(accountID, chGeneral, "m1-r1", "Lukas Weber", false,
                "Sensor bay 3 calibrated and reporting nominal values.",
                offsetMinutes: -145, parent: MessageID("m1")),
            msg(accountID, chGeneral, "m1-r2", profile.userDisplayName, true,
                "Logged in the Harbor shift journal.",
                offsetMinutes: -120, parent: MessageID("m1")),
        ]

        let conversations: [Conversation] = [
            Conversation(
                key: ConversationKey(accountID: accountID, chatID: dmSara),
                kind: .direct,
                title: "Sara Al-Mansoor",
                subtitle: "Operations Lead",
                participants: ["Sara Al-Mansoor", profile.userDisplayName],
                lastActivityAt: baseDate.addingTimeInterval(-18 * 60),
                unreadCount: 0,
                lastReadMessageID: MessageID("s4"),
                peerID: UserID("user-sara")
            ),
            Conversation(
                key: ConversationKey(accountID: accountID, chatID: grpOps),
                kind: .group,
                title: "Field Ops Sync",
                subtitle: "Sara, Lukas, Jonas",
                participants: ["Sara Al-Mansoor", "Lukas Weber", profile.userDisplayName],
                lastActivityAt: baseDate.addingTimeInterval(-100 * 60),
                unreadCount: 0,
                lastReadMessageID: MessageID("o3")
            ),
            Conversation(
                key: ConversationKey(accountID: accountID, chatID: chGeneral),
                kind: .channel,
                title: "#general",
                subtitle: "Harbor Operations",
                participants: ["Sara Al-Mansoor", "Lukas Weber", profile.userDisplayName],
                lastActivityAt: baseDate.addingTimeInterval(-120 * 60),
                unreadCount: 1,
                lastReadMessageID: MessageID("m1-r1")
            ),
        ]

        return AccountSeed(
            profile: profile,
            conversations: conversations,
            messagesByChat: [
                dmSara: saraMessages,
                grpOps: opsMessages,
                chGeneral: generalMessages,
            ],
            calendarEvents: makeHarborCalendar(profile: profile),
            mailFolders: makeDefaultMailFolders(accountID: accountID),
            mailMessages: makeHarborMail(profile: profile),
            presence: [profile.userID: .busy, UserID("user-sara"): .away]
        )
    }

    private static func makeSyntheticSeed(
        profile: AccountProfile,
        conversationCount: Int,
        messagesPerConversation: Int
    ) -> AccountSeed {
        let accountID = profile.id
        let authors = ["Elena Novak", "Tariq Haddad", "Mei Chen", "Sara Al-Mansoor", "Lukas Weber", profile.userDisplayName]
        var conversations: [Conversation] = []
        var messagesByChat: [ChatID: [ChatMessage]] = [:]

        for index in 0..<conversationCount {
            let kind: ConversationKind
            let chatID: ChatID
            let title: String
            let subtitle: String?

            if index == 0 {
                kind = .channel
                chatID = ChatID("general")
                title = "#general"
                subtitle = "\(profile.displayName) Workspace"
            } else if index % 3 == 0 {
                kind = .channel
                chatID = ChatID("ch-\(index)")
                title = "#stream-\(index)"
                subtitle = "\(profile.displayName) Engineering"
            } else if index % 3 == 1 {
                kind = .direct
                chatID = ChatID("dm-\(index)")
                title = "Teammate \(index)"
                subtitle = "Direct conversation"
            } else {
                kind = .group
                chatID = ChatID("grp-\(index)")
                title = "Working Group \(index)"
                subtitle = "4 members"
            }

            var messages: [ChatMessage] = []
            messages.reserveCapacity(messagesPerConversation)
            var currentRootID: MessageID?

            for msgIndex in 0..<messagesPerConversation {
                let messageID = (index == 0 && msgIndex == 0) ? MessageID("m1") : MessageID("m-\(index)-\(msgIndex)")
                let sender = authors[(index + msgIndex) % authors.count]
                let isCurrentUser = sender == profile.userDisplayName
                let parentID: MessageID?
                if kind == .channel && msgIndex % 5 != 0, let root = currentRootID {
                    parentID = root
                } else {
                    parentID = nil
                    currentRootID = messageID
                }
                let timestamp = baseDate.addingTimeInterval(Double(-((messagesPerConversation - msgIndex) * 90 + index * 30)))
                messages.append(
                    ChatMessage(
                        key: MessageKey(accountID: accountID, chatID: chatID, messageID: messageID),
                        senderName: sender,
                        isFromCurrentUser: isCurrentUser,
                        body: "[\(profile.displayName)] Deterministic message \(msgIndex + 1) in \(title): verifying smooth scrolling and isolated workspace state.",
                        timestamp: timestamp,
                        parentMessageID: parentID
                    )
                )
            }

            let lastMessage = messages.last
            conversations.append(
                Conversation(
                    key: ConversationKey(accountID: accountID, chatID: chatID),
                    kind: kind,
                    title: title,
                    subtitle: subtitle,
                    participants: [authors[0], authors[1], profile.userDisplayName],
                    lastActivityAt: lastMessage?.timestamp ?? baseDate,
                    unreadCount: index % 4 == 0 ? 1 : 0,
                    lastReadMessageID: lastMessage?.messageID
                )
            )
            messagesByChat[chatID] = messages
        }

        return AccountSeed(
            profile: profile,
            conversations: conversations,
            messagesByChat: messagesByChat
        )
    }

    private static func makeDefaultMailFolders(accountID: AccountID) -> [MailFolder] {
        [
            MailFolder(id: .inbox, accountID: accountID, kind: .inbox, displayName: "Inbox"),
            MailFolder(id: .sent, accountID: accountID, kind: .sent, displayName: "Sent"),
            MailFolder(id: .drafts, accountID: accountID, kind: .drafts, displayName: "Drafts"),
            MailFolder(id: .archive, accountID: accountID, kind: .archive, displayName: "Archive"),
            MailFolder(id: .trash, accountID: accountID, kind: .trash, displayName: "Trash"),
        ]
    }

    private static func makeCedarCalendar(profile: AccountProfile) -> [CalendarEvent] {
        let id = profile.id
        let d = { (hours: Double) in baseDate.addingTimeInterval(hours * 3600) }
        return [
            CalendarEvent(
                key: CalendarEventKey(accountID: id, eventID: CalendarEventID("evt-standup")),
                subject: "[Cedar] Weekly Engineering Sync",
                start: d(1), end: d(1.75),
                location: "Microsoft Teams Meeting",
                organizerName: "Elena Novak", organizerEmail: "elena@northwind.example",
                attendees: [
                    CalendarAttendee(name: "Elena Novak", email: "elena@northwind.example", status: .organizer, isOrganizer: true),
                    CalendarAttendee(name: "Mina Patel", email: "mina@northwind.example", status: .accepted),
                    CalendarAttendee(name: "Tariq Haddad", email: "tariq@northwind.example", status: .accepted),
                    CalendarAttendee(name: "Mei Chen", email: "mei@northwind.example", status: .tentative),
                ],
                bodyPreview: "Rehearse the calendar demo and review the launch checklist.",
                onlineMeetingURL: URL(string: "https://teams.microsoft.com/l/meetup-join/demo-q4-launch-sync"),
                responseStatus: .accepted
            ),
            CalendarEvent(
                key: CalendarEventKey(accountID: id, eventID: CalendarEventID("evt-1on1")),
                subject: "1:1 Elena & Mina",
                start: d(4), end: d(4.5),
                location: "Studio Room B",
                organizerName: "Mina Patel", organizerEmail: "mina@northwind.example",
                attendees: [
                    CalendarAttendee(name: "Mina Patel", email: "mina@northwind.example", status: .organizer, isOrganizer: true),
                    CalendarAttendee(name: "Elena Novak", email: "elena@northwind.example", status: .accepted),
                ],
                bodyPreview: "Roadmap priorities, Q1 staffing, and benchmark targets.",
                responseStatus: .organizer
            ),
            CalendarEvent(
                key: CalendarEventKey(accountID: id, eventID: CalendarEventID("evt-design")),
                subject: "Design Systems & Fluent Polish",
                start: d(26), end: d(27),
                location: "Microsoft Teams Meeting",
                organizerName: "Mei Chen", organizerEmail: "mei@northwind.example",
                attendees: [
                    CalendarAttendee(name: "Mei Chen", email: "mei@northwind.example", status: .organizer, isOrganizer: true),
                    CalendarAttendee(name: "Mina Patel", email: "mina@northwind.example", status: .none),
                ],
                bodyPreview: "Walk through sidebar density, dark mode contrast, and calendar grid spacing.",
                onlineMeetingURL: URL(string: "https://teams.microsoft.com/l/meetup-join/demo-design-polish"),
                responseStatus: .none
            ),
            CalendarEvent(
                key: CalendarEventKey(accountID: id, eventID: CalendarEventID("evt-retro")),
                subject: "Architecture Retro",
                start: d(50), end: d(51),
                location: "Microsoft Teams Meeting",
                organizerName: "Tariq Haddad", organizerEmail: "tariq@northwind.example",
                attendees: [
                    CalendarAttendee(name: "Tariq Haddad", email: "tariq@northwind.example", status: .organizer, isOrganizer: true),
                    CalendarAttendee(name: "Mina Patel", email: "mina@northwind.example", status: .tentative),
                ],
                bodyPreview: "Post-release lessons learned and cache retention review.",
                onlineMeetingURL: URL(string: "https://teams.microsoft.com/l/meetup-join/demo-arch-retro"),
                responseStatus: .tentative
            ),
        ]
    }

    private static func makeHarborCalendar(profile: AccountProfile) -> [CalendarEvent] {
        let id = profile.id
        let d = { (hours: Double) in baseDate.addingTimeInterval(hours * 3600) }
        return [
            CalendarEvent(
                key: CalendarEventKey(accountID: id, eventID: CalendarEventID("evt-standup")),
                subject: "[Harbor] Dock Telemetry Standup",
                start: d(2), end: d(2.5),
                location: "Microsoft Teams Meeting",
                organizerName: "Sara Al-Mansoor", organizerEmail: "sara@harborlabs.example",
                attendees: [
                    CalendarAttendee(name: "Sara Al-Mansoor", email: "sara@harborlabs.example", status: .organizer, isOrganizer: true),
                    CalendarAttendee(name: "Jonas Lind", email: "jonas@harborlabs.example", status: .accepted),
                    CalendarAttendee(name: "Lukas Weber", email: "lukas@harborlabs.example", status: .accepted),
                ],
                bodyPreview: "Sensor bay 3 calibration check and dock shift handoff.",
                onlineMeetingURL: URL(string: "https://teams.microsoft.com/l/meetup-join/demo-harbor-standup"),
                responseStatus: .accepted
            ),
            CalendarEvent(
                key: CalendarEventKey(accountID: id, eventID: CalendarEventID("evt-roster")),
                subject: "On-Call Shift Roster Review",
                start: d(28), end: d(29),
                location: "Harbor Ops Deck",
                organizerName: "Lukas Weber", organizerEmail: "lukas@harborlabs.example",
                attendees: [
                    CalendarAttendee(name: "Lukas Weber", email: "lukas@harborlabs.example", status: .organizer, isOrganizer: true),
                    CalendarAttendee(name: "Jonas Lind", email: "jonas@harborlabs.example", status: .none),
                ],
                bodyPreview: "Confirm holiday coverage and staging bucket retention alerts.",
                responseStatus: .none
            ),
        ]
    }

    private static func makeCedarMail(profile: AccountProfile) -> [MailMessage] {
        let id = profile.id
        let mina = MailAddress(name: profile.userDisplayName, address: "mina@northwind.example")
        let elena = MailAddress(name: "Elena Novak", address: "elena@northwind.example")
        let finance = MailAddress(name: "Northwind Finance", address: "finance@northwind.example")
        let security = MailAddress(name: "Security Team", address: "secops@northwind.example")
        let mei = MailAddress(name: "Mei Chen", address: "mei@northwind.example")
        let m = { (minutes: Double) in baseDate.addingTimeInterval(minutes * 60) }

        return [
            MailMessage(
                key: MailMessageKey(accountID: id, messageID: MailMessageID("mail-1")),
                folderID: .inbox,
                subject: "[Cedar] Launch checklist for review",
                from: elena,
                to: [mina],
                cc: [mei],
                receivedAt: m(-25),
                bodyPreview: "Hi Mina, I’ve attached the checklist for today’s rehearsal.",
                bodyText: "Hi Mina,\n\nI’ve attached the checklist for today’s rehearsal. Please check the calendar section.\n\nCan you send your feedback by 14:00? I’ll share the final version with the pilot group.\n\nBest,\nElena",
                isRead: false,
                isFlagged: true,
                hasAttachments: true,
                importance: .high
            ),
            MailMessage(
                key: MailMessageKey(accountID: id, messageID: MailMessageID("mail-2")),
                folderID: .inbox,
                subject: "Invoice #NW-2026-412 — Cloud Build Runners",
                from: finance,
                to: [mina],
                receivedAt: m(-140),
                bodyPreview: "Monthly invoice for macOS CI runners is ready for approval in the finance portal.",
                bodyText: "Hello Mina,\n\nInvoice #NW-2026-412 for December macOS build runners ($420.00) is ready for your approval.\n\nNo action is needed if the cost center remains Engineering-Core.\n\nRegards,\nNorthwind Finance",
                isRead: false,
                isFlagged: false,
                hasAttachments: true,
                importance: .normal
            ),
            MailMessage(
                key: MailMessageKey(accountID: id, messageID: MailMessageID("mail-3")),
                folderID: .inbox,
                subject: "Entra App Registration Review — PKCE Redirect Confirmed",
                from: security,
                to: [mina],
                cc: [elena],
                receivedAt: m(-320),
                bodyPreview: "We verified the public desktop client uses PKCE with no client secret and minimal Graph scopes.",
                bodyText: "Hi Mina,\n\nWe completed the review of the internal Entra desktop app registration:\n- Public client with PKCE (S256), zero client secret\n- Custom redirect URI teamslite://auth/callback\n- Keychain-only token storage\n\nApproved for internal pilot.\n\nSecurity Team",
                isRead: true,
                isFlagged: false,
                hasAttachments: false,
                importance: .normal
            ),
            MailMessage(
                key: MailMessageKey(accountID: id, messageID: MailMessageID("mail-4")),
                folderID: .sent,
                subject: "Re: Sidebar typography & dark mode tokens",
                from: mina,
                to: [mei],
                receivedAt: m(-210),
                bodyPreview: "Looks crisp in both light and dark appearance — let's ship it with the Teams rail.",
                bodyText: "Hi Mei,\n\nLooks crisp in both light and dark appearance — let's ship it with the Teams rail.\n\nThanks,\nMina",
                isRead: true,
                isFlagged: false,
                hasAttachments: false,
                importance: .normal
            ),
            MailMessage(
                key: MailMessageKey(accountID: id, messageID: MailMessageID("mail-5")),
                folderID: .archive,
                subject: "Q3 Engineering Offsite Notes",
                from: elena,
                to: [mina, mei],
                receivedAt: m(-4320),
                bodyPreview: "Archived summary of Q3 retrospective action items.",
                bodyText: "Archived summary of Q3 retrospective action items. All tasks completed.",
                isRead: true,
                isFlagged: false,
                hasAttachments: false,
                importance: .low
            ),
        ]
    }

    private static func makeHarborMail(profile: AccountProfile) -> [MailMessage] {
        let id = profile.id
        let jonas = MailAddress(name: profile.userDisplayName, address: "jonas@harborlabs.example")
        let sara = MailAddress(name: "Sara Al-Mansoor", address: "sara@harborlabs.example")
        let lukas = MailAddress(name: "Lukas Weber", address: "lukas@harborlabs.example")
        let m = { (minutes: Double) in baseDate.addingTimeInterval(minutes * 60) }

        return [
            MailMessage(
                key: MailMessageKey(accountID: id, messageID: MailMessageID("mail-1")),
                folderID: .inbox,
                subject: "[Harbor] Sensor Bay 3 Calibration Report",
                from: sara,
                to: [jonas],
                cc: [lukas],
                receivedAt: m(-35),
                bodyPreview: "Jonas, all checksums on the staging archive matched and sensor bay 3 is nominal.",
                bodyText: "Hi Jonas,\n\nAll checksums on the staging archive matched and sensor bay 3 is reporting nominal values.\n\nCan you confirm the shift rotation for next Tuesday?\n\nBest,\nSara",
                isRead: false,
                isFlagged: true,
                hasAttachments: true,
                importance: .high
            ),
            MailMessage(
                key: MailMessageKey(accountID: id, messageID: MailMessageID("mail-2")),
                folderID: .inbox,
                subject: "Harbor Labs Holiday Schedule",
                from: lukas,
                to: [jonas, sara],
                receivedAt: m(-260),
                bodyPreview: "Updated holiday coverage roster for Harbor operations.",
                bodyText: "Team,\n\nHere is the updated holiday coverage roster for Harbor operations. Let me know if you need any swaps.\n\nLukas",
                isRead: true,
                isFlagged: false,
                hasAttachments: false,
                importance: .normal
            ),
            MailMessage(
                key: MailMessageKey(accountID: id, messageID: MailMessageID("mail-3")),
                folderID: .sent,
                subject: "Telemetry archive sync complete",
                from: jonas,
                to: [sara],
                receivedAt: m(-90),
                bodyPreview: "Staging bucket sync finished cleanly with zero retries.",
                bodyText: "Hi Sara,\n\nStaging bucket sync finished cleanly with zero retries.\n\nJonas",
                isRead: true,
                isFlagged: false,
                hasAttachments: false,
                importance: .normal
            ),
        ]
    }

    private static func msg(
        _ accountID: AccountID,
        _ chatID: ChatID,
        _ rawMessageID: String,
        _ senderName: String,
        _ isFromCurrentUser: Bool,
        _ body: String,
        offsetMinutes: Int,
        parent: MessageID? = nil,
        reactions: [MessageReaction] = [],
        mentions: [Mention]? = nil
    ) -> ChatMessage {
        ChatMessage(
            key: MessageKey(accountID: accountID, chatID: chatID, messageID: MessageID(rawMessageID)),
            senderName: senderName,
            isFromCurrentUser: isFromCurrentUser,
            body: body,
            timestamp: baseDate.addingTimeInterval(Double(offsetMinutes * 60)),
            parentMessageID: parent,
            reactions: reactions, mentions: mentions
        )
    }
}
