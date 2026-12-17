import SwiftUI
import TeamsFastCore

struct ActivityView: View {
    let coordinator: AppCoordinator
    let workspace: AccountWorkspace

    var body: some View {
        let accountAlerts = coordinator.alerts.filter { $0.destination.accountID == workspace.accountID }
        let unreadChats = workspace.orderedConversations.filter { $0.unreadCount > 0 }
        let mentions = workspace.mentionsOfMe
        let inbox = workspace.mailFolders.first { $0.kind == .inbox }?.id ?? .inbox
        let unreadMails = workspace.mailMessages(in: inbox).filter { !$0.isRead }
        let upcoming = Array(workspace.upcomingEvents.prefix(5))

        VStack(spacing: 0) {
            HStack {
                Text("Activity")
                    .font(.system(size: 16, weight: .bold))
                Text(workspace.profile.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Read all chats and channels", systemImage: "checkmark.circle") {
                    workspace.markAllRead()
                }
                .disabled(!workspace.hasUnreadConversations)
            }
            .padding(.horizontal, 18)
            .frame(height: 50)
            .background(TeamsPalette.card)

            Divider()

            if mentions.isEmpty && accountAlerts.isEmpty && unreadChats.isEmpty && unreadMails.isEmpty && upcoming.isEmpty {
                ContentUnavailableView(
                    "All Caught Up",
                    systemImage: "checkmark.circle",
                    description: Text("No unread messages, alerts, or upcoming meetings in \(workspace.profile.displayName).")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if !mentions.isEmpty {
                            sectionHeader("Mentions")
                            ForEach(mentions) { message in
                                let chat = workspace.conversation(for: message.key.chatID)
                                activityCard(icon: "at", tint: TeamsPalette.brand,
                                             title: "\(message.senderName) in \(chat?.title ?? "Chat")",
                                             subtitle: message.body, timestamp: message.timestamp) {
                                    coordinator.openDestination(Destination(
                                        accountID: workspace.accountID, sessionGeneration: workspace.sessionGeneration,
                                        chatID: message.key.chatID, targetMessageID: message.messageID
                                    ))
                                }
                            }
                        }
                        if !accountAlerts.isEmpty {
                            sectionHeader("Recent Alerts")
                            ForEach(accountAlerts) { alert in
                                activityCard(
                                    icon: "bell.badge.fill",
                                    tint: TeamsPalette.brand,
                                    title: "\(alert.senderName) in \(alert.conversationTitle)",
                                    subtitle: alert.preview,
                                    timestamp: alert.receivedAt
                                ) {
                                    _ = coordinator.openAlert(alert)
                                }
                            }
                        }

                        if !unreadChats.isEmpty {
                            sectionHeader("Unread chats and channels")
                            ForEach(unreadChats) { conv in
                                activityCard(
                                    icon: conv.kind.symbolName,
                                    tint: TeamsPalette.brand,
                                    title: "\(conv.iconPairedTitle) (\(conv.unreadCount) unread)",
                                    subtitle: workspace.preview(for: conv) ?? conv.subtitle ?? "",
                                    timestamp: conv.lastActivityAt
                                ) {
                                    _ = coordinator.openDestination(Destination(
                                        accountID: workspace.accountID,
                                        sessionGeneration: workspace.sessionGeneration,
                                        chatID: conv.chatID
                                    ))
                                }
                            }
                        }

                        if !unreadMails.isEmpty {
                            sectionHeader("Unread mail")
                            ForEach(unreadMails) { mail in
                                activityCard(
                                    icon: "envelope.badge.fill",
                                    tint: workspace.profile.badgeTone.color,
                                    title: mail.subject,
                                    subtitle: "\(mail.from.displayText) — \(mail.bodyPreview)",
                                    timestamp: mail.receivedAt
                                ) {
                                    _ = coordinator.openMail(
                                        accountID: workspace.accountID,
                                        sessionGeneration: workspace.sessionGeneration,
                                        folderID: mail.folderID,
                                        messageID: mail.messageID
                                    )
                                }
                            }
                        }

                        if !upcoming.isEmpty {
                            sectionHeader("Upcoming Meetings")
                            ForEach(upcoming) { event in
                                activityCard(
                                    icon: "calendar",
                                    tint: TeamsPalette.brand,
                                    title: event.subject,
                                    subtitle: "\(event.organizerName)\(event.location.map { " · \($0)" } ?? "")",
                                    timestamp: event.start
                                ) {
                                    _ = coordinator.openCalendarEvent(
                                        accountID: workspace.accountID,
                                        sessionGeneration: workspace.sessionGeneration,
                                        eventID: event.eventID
                                    )
                                }
                            }
                        }
                    }
                    .padding(18)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TeamsPalette.canvas)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
    }

    private func activityCard(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String,
        timestamp: Date,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(tint.opacity(0.14))
                    .frame(width: 34, height: 34)
                    .overlay(Image(systemName: icon).foregroundStyle(tint))

                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer()
                        Text(timestamp.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text(subtitle)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TeamsPalette.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(TeamsPalette.cardBorder, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
