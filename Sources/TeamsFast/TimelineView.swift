import AppKit
import SwiftUI
import TeamsFastCore

struct TimelineView: View {
    let coordinator: AppCoordinator
    let workspace: AccountWorkspace
    var focusedTarget: FocusState<FocusTarget?>.Binding

    @State private var jumpToBottomToken = UUID()
    @State private var sharedChat: ConversationKey?
    @State private var showingPeople = false
    @State private var pendingMeeting: MeetingHandoffRequest?

    var body: some View {
        VStack(spacing: 0) {
            if let conversation = workspace.selectedConversation {
                header(conversation)
                    .id(ObjectIdentifier(workspace))
                Divider()
            }

            if case .unavailable(let reason) = workspace.connectionState {
                HStack {
                    Label(reason, systemImage: "wifi.exclamationmark")
                    Spacer()
                    Button("Reconnect") {
                        Task { await coordinator.reconnectAccount(workspace.accountID) }
                    }
                }
                .padding(10)
                .background(.orange.opacity(0.12))
            }

            if let conversation = workspace.selectedConversation {
                let chatID = conversation.chatID
                if workspace.hasMoreMessages(for: chatID) {
                    let loading = workspace.isLoadingOlderMessages(for: chatID)
                    Button(loading ? "Loading…" : "Load older messages") {
                        Task { await workspace.loadOlderMessages(for: chatID) }
                    }
                    .disabled(loading)
                    .buttonStyle(.borderless)
                    .font(.callout)
                    .padding(.vertical, 6)
                }

                if sharedChat == conversation.key {
                    SharedView(workspace: workspace, conversation: conversation) { destination in
                        sharedChat = nil
                        coordinator.openDestination(destination)
                    }
                    .id(conversation.key)
                } else {
                    NativeTimelineView(
                        workspace: workspace,
                        conversation: conversation,
                        snapshot: workspace.timelineSnapshot(for: chatID),
                        timelineRevision: workspace.timelineRevision,
                        canLoadPhotos: workspace.canLoadPhotos,
                        activeReplyRootID: workspace.draft(for: chatID).replyingToMessageID,
                        highlightedMessageKey: coordinator.highlightedMessageKey,
                        scrollTargetMessageKey: coordinator.scrollTargetMessageKey,
                        scrollTargetToken: coordinator.scrollTargetToken,
                        jumpToBottomToken: jumpToBottomToken,
                        onReply: { messageID in
                            workspace.setReplyingTo(messageID, for: chatID)
                            focusedTarget.wrappedValue = .composer
                        },
                        onOpenMeeting: { url in
                            pendingMeeting = coordinator.meetingHandoffRequest(for: url, in: conversation, workspace: workspace)
                        }
                    )
                    .overlay(alignment: .bottomTrailing) {
                        let unseen = workspace.unseenBelowCount(for: chatID)
                        if unseen > 0 {
                            Button {
                                workspace.jumpToBottom(for: chatID)
                                jumpToBottomToken = UUID()
                            } label: {
                                Label("\(unseen) new \(unseen == 1 ? "message" : "messages")", systemImage: "arrow.down")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(TeamsPalette.brand)
                            .padding(14)
                        }
                    }
                }
                ComposerView(workspace: workspace, chatID: chatID, focusedTarget: focusedTarget)
                    .id(conversation.key)
                    .id(ObjectIdentifier(workspace))
            } else {
                ContentUnavailableView(
                    "Select a Conversation",
                    systemImage: "bubble.left.and.bubble.right",
                    description: Text("Choose a chat or channel, or press ⌘K to jump.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TeamsPalette.canvas)
        .onChange(of: workspace.selectedConversation?.key) {
            sharedChat = nil
            showingPeople = false
        }
        .onChange(of: coordinator.scrollTargetToken) { sharedChat = nil }
        .onChange(of: ObjectIdentifier(workspace)) { pendingMeeting = nil }
        .alert("Open Meeting in Browser", isPresented: Binding(
            get: { pendingMeeting != nil },
            set: { if !$0 { pendingMeeting = nil } }
        ), presenting: pendingMeeting) { meeting in
            Button("Open in Browser") {
                if coordinator.selectedWorkspace === workspace, meeting.accountID == workspace.accountID {
                    NSWorkspace.shared.open(meeting.url)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { meeting in
            Text("\(meeting.accountDisplayName) · \(meeting.userDisplayName)\n\n\(meeting.url.absoluteString)")
        }
    }

    private func header(_ conversation: Conversation) -> some View {
        HStack(spacing: 10) {
            if conversation.kind == .direct {
                ProfileAvatar(workspace: workspace, userID: conversation.peerID, name: conversation.title, size: 32)
            } else if conversation.kind == .channel {
                ChannelPicture(workspace: workspace, channel: conversation, size: 34)
            } else {
                Image(systemName: conversation.isMeeting ? "video" : conversation.kind.symbolName)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(TeamsPalette.brand)
                    .frame(width: 32, height: 32)
                    .background(TeamsPalette.brandTint, in: RoundedRectangle(cornerRadius: 8))
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(conversation.iconPairedTitle)
                    .font(.system(size: 16, weight: .semibold))
                if conversation.kind == .direct, workspace.presence(for: conversation) != .unknown {
                    Text(workspace.presence(for: conversation).title).font(.callout).foregroundStyle(.secondary)
                } else if let subtitle = conversation.subtitle, subtitle != conversation.title {
                    Text(subtitle).font(.callout).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .help(conversation.title)

            ForEach([false, true], id: \.self) { shared in
                let selected = shared == (sharedChat == conversation.key)
                Button(shared ? "Shared" : "Chat") { sharedChat = shared ? conversation.key : nil }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .frame(height: 56)
                    .overlay(alignment: .bottom) {
                        if selected { Rectangle().fill(TeamsPalette.brand).frame(height: 3) }
                    }
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
            if conversation.kind == .group {
                Button { showingPeople.toggle() } label: {
                    Image(systemName: "person.2").font(.title3)
                }
                .buttonStyle(.plain)
                .help("View participants")
                .accessibilityLabel("View participants")
                .popover(isPresented: $showingPeople) {
                    ParticipantsView(workspace: workspace, conversation: conversation)
                }
            }
            CallButtons(workspace: workspace, conversation: conversation)
                .id(conversation.key)
            Button {
                coordinator.messageSearchScope = .currentChat
                coordinator.isMessageSearchPresented = true
            } label: {
                Image(systemName: "magnifyingglass").font(.title3).frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help("Search this conversation")
            .accessibilityLabel("Search this conversation")
        }
        .padding(.horizontal, 20)
        .frame(height: 56)
    }
}
