import AppKit
import SwiftUI
import TeamsLiteCore

struct TimelineView: View {
    let coordinator: AppCoordinator
    let workspace: AccountWorkspace
    var focusedTarget: FocusState<FocusTarget?>.Binding

    @State private var jumpToBottomToken: UUID = UUID()
    @State private var pendingMeetingHandoff: MeetingHandoffRequest?

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            Divider()

            if case .unavailable(let reason) = workspace.connectionState {
                unavailableBanner(reason: reason)
                Divider()
            }

            if let conversation = workspace.selectedConversation {
                if workspace.hasMoreMessages(for: conversation.chatID) {
                    loadOlderBar(for: conversation.chatID)
                    Divider()
                }

                ZStack(alignment: .bottomTrailing) {
                    NativeTimelineView(
                        workspace: workspace,
                        conversation: conversation,
                        snapshot: workspace.timelineSnapshot(for: conversation.chatID),
                        timelineRevision: workspace.timelineRevision,
                        activeReplyRootID: workspace.draft(for: conversation.chatID).replyingToMessageID,
                        highlightedMessageKey: coordinator.highlightedMessageKey,
                        scrollTargetMessageKey: coordinator.scrollTargetMessageKey,
                        scrollTargetToken: coordinator.scrollTargetToken,
                        jumpToBottomToken: jumpToBottomToken,
                        onReplyInThread: { messageID in
                            workspace.setReplyingTo(messageID, for: conversation.chatID)
                            focusedTarget.wrappedValue = .composer
                        },
                        onToggleReaction: { emoji, messageID in
                            _ = workspace.toggleReaction(emoji: emoji, on: messageID, in: conversation.chatID)
                        },
                        onOpenMeetingURL: { url in
                            if let request = coordinator.meetingHandoffRequest(
                                for: url,
                                in: conversation,
                                workspace: workspace
                            ) {
                                pendingMeetingHandoff = request
                            }
                        },
                        onScrollAnchorChanged: { chatID, anchor in
                            workspace.updateScrollAnchor(anchor, for: chatID)
                        }
                    )

                    let unseenBelow = workspace.unseenBelowCount(for: conversation.chatID)
                    if unseenBelow > 0 {
                        Button {
                            workspace.jumpToBottom(for: conversation.chatID)
                            jumpToBottomToken = UUID()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.down")
                                    .font(.caption.weight(.semibold))
                                Text("\(unseenBelow) new \(unseenBelow == 1 ? "message" : "messages")")
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(TeamsPalette.brand, in: Capsule())
                            .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 18)
                        .padding(.bottom, 14)
                        .accessibilityLabel("Jump to \(unseenBelow) new messages at bottom")
                    }
                }

                Divider()

                ComposerView(
                    workspace: workspace,
                    chatID: conversation.chatID,
                    focusedTarget: focusedTarget
                )
            } else {
                ContentUnavailableView(
                    "Select a Conversation",
                    systemImage: "bubble.left.and.bubble.right",
                    description: Text("Choose a chat or channel from the list, or press ⌘K to jump.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TeamsPalette.canvas)
        .alert(
            "Open Meeting in Browser",
            isPresented: Binding(
                get: { pendingMeetingHandoff != nil },
                set: { if !$0 { pendingMeetingHandoff = nil } }
            ),
            presenting: pendingMeetingHandoff
        ) { request in
            Button("Open in Browser") {
                NSWorkspace.shared.open(request.url)
                pendingMeetingHandoff = nil
            }
            Button("Cancel", role: .cancel) {
                pendingMeetingHandoff = nil
            }
        } message: { request in
            Text("Hand off this meeting link to your default browser for \(request.accountDisplayName) (\(request.userDisplayName) · \(request.tenantName))?\n\n\(request.url.absoluteString)")
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            if let conversation = workspace.selectedConversation {
                if conversation.kind == .channel {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(TeamsPalette.brand.opacity(0.14))
                        .frame(width: 30, height: 30)
                        .overlay(
                            Image(systemName: "number")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(TeamsPalette.brand)
                        )
                } else {
                    AvatarBadgeView(
                        name: conversation.title,
                        size: 30,
                        tint: workspace.profile.badgeTone.color,
                        showPresence: conversation.kind == .direct,
                        isOnline: workspace.connectionState.isConnected
                    )
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(conversation.iconPairedTitle)
                        .font(.system(size: 15, weight: .bold))
                        .lineLimit(1)

                    if let subtitle = conversation.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                // Authentic Teams active tab indicator
                VStack(spacing: 4) {
                    Text(conversation.kind == .channel ? "Posts" : "Chat")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(TeamsPalette.brand)
                    Rectangle()
                        .fill(TeamsPalette.brand)
                        .frame(width: 36, height: 2.5)
                        .clipShape(Capsule())
                }
                .padding(.leading, 12)
                .padding(.top, 8)
            } else {
                Text(workspace.profile.displayName)
                    .font(.headline)
            }

            Spacer()

            HStack(spacing: 5) {
                Circle()
                    .fill(workspace.connectionState.isConnected ? workspace.profile.badgeTone.color : .orange)
                    .frame(width: 7, height: 7)
                Text("\(workspace.profile.displayName) · \(workspace.profile.tenantName)")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.05), in: Capsule())
        }
        .padding(.horizontal, 16)
        .frame(height: 50)
        .background(TeamsPalette.card)
    }

    private func loadOlderBar(for chatID: ChatID) -> some View {
        let isLoading = workspace.isLoadingOlderMessages(for: chatID)
        return HStack(spacing: 8) {
            Spacer()
            if isLoading {
                ProgressView()
                    .controlSize(.small)
                Text("Loading older messages…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Button {
                    Task { @MainActor in await workspace.loadOlderMessages(for: chatID) }
                } label: {
                    Label("Load older messages", systemImage: "clock.arrow.circlepath")
                        .font(.caption)
                        .fontWeight(.medium)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(TeamsPalette.brand)
            }
            Spacer()
        }
        .padding(.vertical, 6)
        .background(TeamsPalette.card)
    }

    private func unavailableBanner(reason: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi.exclamationmark")
                .foregroundStyle(.orange)
            Text(reason)
                .font(.callout)
            Spacer()
            Button("Reconnect") {
                Task { @MainActor in await coordinator.reconnectAccount(workspace.accountID) }
            }
            .buttonStyle(.borderedProminent)
            .tint(TeamsPalette.brand)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.12))
    }
}
