import Foundation

public struct AccountSeed: Equatable, Sendable {
    public let profile: AccountProfile
    public let conversations: [Conversation]
    public let messagesByChat: [ChatID: [ChatMessage]]

    public init(
        profile: AccountProfile,
        conversations: [Conversation],
        messagesByChat: [ChatID: [ChatMessage]]
    ) {
        self.profile = profile
        self.conversations = conversations
        self.messagesByChat = messagesByChat
    }
}

public enum DemoFixtures {
    /// Fixed deterministic anchor timestamp (2026-12-14 09:00:00 UTC).
    public static let baseDate = Date(timeIntervalSince1970: 1_797_238_800)

    public static func makeDemoPair(sameTenant: Bool = false) -> (cedar: AccountSeed, harbor: AccountSeed) {
        let cedarID = AccountID("acct-cedar-01")
        let harborID = AccountID("acct-harbor-02")

        let cedarProfile = AccountProfile(
            id: cedarID,
            displayName: "Cedar",
            userDisplayName: "Mina Patel",
            userID: UserID("user-mina"),
            tenantID: TenantID("tenant-northwind"),
            tenantName: "Northwind Studio",
            badgeTone: .pine
        )

        let harborProfile = AccountProfile(
            id: harborID,
            displayName: "Harbor",
            userDisplayName: "Jonas Lind",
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
        let cedarProfile = AccountProfile(
            id: AccountID("acct-bench-cedar"),
            displayName: "Cedar",
            userDisplayName: "Mina Patel",
            userID: UserID("user-mina"),
            tenantID: TenantID("tenant-northwind"),
            tenantName: "Northwind Studio",
            badgeTone: .pine
        )
        let harborProfile = AccountProfile(
            id: AccountID("acct-bench-harbor"),
            displayName: "Harbor",
            userDisplayName: "Jonas Lind",
            userID: UserID("user-jonas"),
            tenantID: TenantID("tenant-harbor"),
            tenantName: "Harbor Labs",
            badgeTone: .cobalt
        )

        return (
            cedar: makeSyntheticSeed(
                profile: cedarProfile,
                conversationCount: conversationsPerAccount,
                messagesPerConversation: messagesPerConversation
            ),
            harbor: makeSyntheticSeed(
                profile: harborProfile,
                conversationCount: conversationsPerAccount,
                messagesPerConversation: messagesPerConversation
            )
        )
    }

    // MARK: - Private Builders

    private static func makeCedarSeed(profile: AccountProfile) -> AccountSeed {
        let accountID = profile.id
        let dmElena = ChatID("dm-elena")
        let grpRelease = ChatID("grp-release")
        let chGeneral = ChatID("general")
        let chDesign = ChatID("design-crit")

        let elenaMessages: [ChatMessage] = [
            msg(accountID, dmElena, "e1", "Elena Novak", false,
                "Morning Mina — did the cold-start numbers settle after removing the extra layout pass?",
                offsetMinutes: -92),
            msg(accountID, dmElena, "e2", profile.userDisplayName, true,
                "Yes, first chat render is noticeably snappier now. I am checking warm switch latency next.",
                offsetMinutes: -86,
                reactions: [
                    MessageReaction(emoji: "🚀", reactors: [ReactionReactor(userID: UserID("user-elena"), displayName: "Elena Novak")]),
                ]),
            msg(accountID, dmElena, "e3", "Elena Novak", false,
                "Great. Whenever you have a minute, check #general — I pinned the Q4 launch checklist there.",
                offsetMinutes: -45),
            msg(accountID, dmElena, "e4", profile.userDisplayName, true,
                "Will jump over with ⌘K right after I finish this note.",
                offsetMinutes: -41),
            msg(accountID, dmElena, "e5", "Elena Novak", false,
                "No rush. Let me know if the thread view keeps your scroll spot when switching workspaces.",
                offsetMinutes: -12),
        ]

        let releaseMessages: [ChatMessage] = [
            msg(accountID, grpRelease, "r1", "Tariq Haddad", false,
                "All offline fixture tests are green on macOS 14+.",
                offsetMinutes: -140),
            msg(accountID, grpRelease, "r2", "Mei Chen", false,
                "Confirmed memory stays well below our initial budget during idle.",
                offsetMinutes: -122),
            msg(accountID, grpRelease, "r3", profile.userDisplayName, true,
                "Awesome. Let's keep the two-account fixture as a permanent regression check.",
                offsetMinutes: -115),
            msg(accountID, grpRelease, "r4", "Elena Novak", false,
                "Agreed — especially the colliding #general and m1 isolation case.",
                offsetMinutes: -50),
        ]

        let generalMessages: [ChatMessage] = [
            msg(accountID, chGeneral, "m1", "Elena Novak", false,
                "[Cedar] Weekly engineering sync starts at 10:00 — Q4 launch checklist is pinned in this thread. Join: https://teams.microsoft.com/l/meetup-join/demo-q4-launch-sync",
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
                "I added the keyboard navigation verification items for ⌘K and Escape focus restore.",
                offsetMinutes: -165, parent: MessageID("m1")),
            msg(accountID, chGeneral, "m1-r2", "Mei Chen", false,
                "Sidebar truncation at larger text sizes looks clean now.",
                offsetMinutes: -152, parent: MessageID("m1")),
            msg(accountID, chGeneral, "m1-r3", profile.userDisplayName, true,
                "Thanks both — I will run the release baseline right after standup.",
                offsetMinutes: -130, parent: MessageID("m1")),
            msg(accountID, chGeneral, "m2", "Mei Chen", false,
                "Reminder: keep all demo fixtures 100% fictional and offline.",
                offsetMinutes: -60),
            msg(accountID, chGeneral, "m2-r1", "Tariq Haddad", false,
                "Double-checked — zero network calls and fixed timestamps across all seeds.",
                offsetMinutes: -48, parent: MessageID("m2")),
        ]

        let designMessages: [ChatMessage] = [
            msg(accountID, chDesign, "d1", "Mei Chen", false,
                "Posted the compact sidebar spacing pass for direct chats, groups and channels.",
                offsetMinutes: -210),
            msg(accountID, chDesign, "d1-r1", "Elena Novak", false,
                "Love the subtle Draft badge — makes unfinished replies easy to spot.",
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
                lastReadMessageID: MessageID("e5")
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
                chGeneral: generalMessages,
                chDesign: designMessages,
            ]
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
                lastReadMessageID: MessageID("s4")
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
            ]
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

    private static func msg(
        _ accountID: AccountID,
        _ chatID: ChatID,
        _ rawMessageID: String,
        _ senderName: String,
        _ isFromCurrentUser: Bool,
        _ body: String,
        offsetMinutes: Int,
        parent: MessageID? = nil,
        reactions: [MessageReaction] = []
    ) -> ChatMessage {
        ChatMessage(
            key: MessageKey(accountID: accountID, chatID: chatID, messageID: MessageID(rawMessageID)),
            senderName: senderName,
            isFromCurrentUser: isFromCurrentUser,
            body: body,
            timestamp: baseDate.addingTimeInterval(Double(offsetMinutes * 60)),
            parentMessageID: parent,
            reactions: reactions
        )
    }
}
