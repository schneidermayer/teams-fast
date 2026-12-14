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
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(workspace.profile.badgeTone.color, in: Capsule())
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
                    description: Text("Choose a chat or channel from the sidebar, or press ⌘K to jump.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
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
        HStack(spacing: 10) {
            if let conversation = workspace.selectedConversation {
                Image(systemName: conversation.kind.symbolName)
                    .font(.title3)
                    .foregroundStyle(workspace.profile.badgeTone.color)

                VStack(alignment: .leading, spacing: 1) {
                    Text(conversation.iconPairedTitle)
                        .font(.headline)
                        .lineLimit(1)

                    if let subtitle = conversation.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            } else {
                Text(workspace.profile.displayName)
                    .font(.headline)
            }

            Spacer()

            Button {
                coordinator.messageSearchScope = .currentWorkspace
                coordinator.isMessageSearchPresented = true
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.callout)
            }
            .buttonStyle(.borderless)
            .help("Search messages (⌘F)")
            .accessibilityLabel("Search local messages")

            Button {
                Task { @MainActor in
                    await workspace.refresh()
                }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.callout)
            }
            .buttonStyle(.borderless)
            .help("Refresh workspace (⌘R)")
            .accessibilityLabel("Refresh \(workspace.profile.displayName)")

            HStack(spacing: 5) {
                Circle()
                    .fill(workspace.connectionState.isConnected ? workspace.profile.badgeTone.color : .orange)
                    .frame(width: 7, height: 7)
                Text("\(workspace.profile.displayName) · \(workspace.profile.tenantName)")
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.05), in: Capsule())

            Menu {
                Button("Inject Message in Other Account") {
                    Task { @MainActor in
                        await coordinator.injectDemoMessageIntoOtherAccount()
                    }
                }
                Button("Fail Next Send Once") {
                    Task { @MainActor in
                        await coordinator.failNextSendOnceInSelectedAccount()
                    }
                }
                Button(workspace.connectionState.isConnected ? "Simulate \(workspace.profile.displayName) Offline" : "Reconnect \(workspace.profile.displayName)") {
                    Task { @MainActor in
                        await coordinator.toggleAvailability(for: workspace.accountID)
                    }
                }
            } label: {
                Label("Demo", systemImage: "sparkles")
                    .font(.caption)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("Demo actions")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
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
                    Task { @MainActor in
                        await workspace.loadOlderMessages(for: chatID)
                    }
                } label: {
                    Label("Load older messages", systemImage: "clock.arrow.circlepath")
                        .font(.caption)
                        .fontWeight(.medium)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Load older messages")
            }
            Spacer()
        }
        .padding(.vertical, 6)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func unavailableBanner(reason: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi.exclamationmark")
                .foregroundStyle(.orange)
            Text(reason)
                .font(.callout)
                .foregroundStyle(.primary)
            Spacer()
            Button("Reconnect") {
                Task { @MainActor in
                    await coordinator.reconnectAccount(workspace.accountID)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.12))
    }
}
