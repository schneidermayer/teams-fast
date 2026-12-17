import SwiftUI
import TeamsFastCore

struct ComposerView: View {
    let workspace: AccountWorkspace
    let chatID: ChatID
    var focusedTarget: FocusState<FocusTarget?>.Binding

    @State private var candidates: [Mention]?
    @State private var selected = 0
    @State private var dismissed = false
    @State private var rosterError: String?

    var body: some View {
        let draft = workspace.draft(for: chatID)
        let writable = workspace.canSend(in: chatID)
        let canSend = writable && workspace.connectionState.isConnected && !draft.isEmpty
        let mentionQuery = draft.mentionQuery
        let picking = mentionQuery != nil && !dismissed && writable && focusedTarget.wrappedValue == .composer
        let query = mentionQuery ?? ""
        let matches = (candidates ?? []).lazy.filter { query.isEmpty || $0.displayName.localizedStandardContains(query) }
        let options = picking ? Array(matches.prefix(6)) : []

        VStack(alignment: .leading, spacing: 8) {
            if let error = workspace.lastErrorMessage, workspace.connectionState.isConnected {
                HStack {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .textSelection(.enabled)
                    Spacer()
                    Button("Dismiss") { workspace.clearError() }
                }
                .font(.callout)
                .padding(8)
                .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            }

            if let rootID = draft.replyingToMessageID {
                let parent = workspace.messages(for: chatID).first { $0.messageID == rootID }
                HStack {
                    Image(systemName: "arrowshape.turn.up.left")
                    Text(parent.map { "Replying to \($0.senderName)" } ?? "Replying in thread")
                        .fontWeight(.medium)
                    if let parent {
                        Text(parent.body).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Button {
                        workspace.setReplyingTo(nil, for: chatID)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Cancel thread reply")
                }
                .font(.callout)
                .padding(8)
                .background(TeamsPalette.brandTint, in: RoundedRectangle(cornerRadius: 6))
            }

            if picking {
                mentionOptions(options)
            }

            HStack(alignment: .bottom, spacing: 10) {
                TextField(
                    writable ? (draft.replyingToMessageID == nil ? "Type a message" : "Reply in thread") : "Read-only",
                    text: Binding(
                        get: { workspace.draft(for: chatID).text },
                        set: { workspace.setDraftText($0, for: chatID) }
                    ),
                    axis: .vertical
                )
                .font(.system(size: 14))
                .textFieldStyle(.plain)
                .lineLimit(1...6)
                .focused(focusedTarget, equals: .composer)
                .disabled(!writable)
                .onChange(of: mentionQuery) { _, _ in
                    selected = 0
                    dismissed = false
                }
                .onKeyPress(keys: [.upArrow, .downArrow, .escape, .tab]) { key in
                    guard picking else { return .ignored }
                    if key.key == .escape {
                        dismissed = true
                    } else if options.isEmpty {
                        return .ignored
                    } else if key.key == .tab {
                        choose(options[selected % options.count])
                    } else {
                        selected = (selected + (key.key == .upArrow ? -1 : 1) + options.count) % options.count
                    }
                    return .handled
                }
                .onSubmit {
                    if picking {
                        if !options.isEmpty { choose(options[selected % options.count]) }
                    } else if canSend {
                        workspace.sendDraft(for: chatID)
                    }
                }
                .accessibilityLabel("Message composer for \(workspace.profile.displayName)")

                if !workspace.pendingSends(for: chatID).isEmpty {
                    ProgressView().controlSize(.small).accessibilityLabel("Sending")
                }

                if writable {
                    Button("Mention someone", systemImage: "at") {
                        let space = draft.text.last.map { $0.isWhitespace ? "" : " " } ?? ""
                        workspace.setDraftText(draft.text + space + "@", for: chatID)
                        focusedTarget.wrappedValue = .composer
                        dismissed = false
                    }
                    .help("Mention someone")
                    Button("Emoji", systemImage: "face.smiling") {
                        focusedTarget.wrappedValue = .composer
                        NSApp.orderFrontCharacterPalette(nil)
                    }
                    .help("Emoji and symbols")
                }

                Button {
                    workspace.sendDraft(for: chatID)
                    focusedTarget.wrappedValue = .composer
                } label: {
                    Image(systemName: canSend ? "paperplane.fill" : "paperplane")
                        .font(.system(size: 16))
                        .foregroundStyle(canSend ? TeamsPalette.brand : Color.secondary)
                        .padding(.leading, 12)
                        .overlay(alignment: .leading) { Divider() }
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .help("Send as \(workspace.profile.userDisplayName) · \(workspace.profile.displayName)")
                .accessibilityLabel("Send message as \(workspace.profile.userDisplayName) in \(workspace.profile.displayName)")
            }
            .buttonStyle(.plain)
            .labelStyle(.iconOnly)
            .font(.system(size: 16))
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(TeamsPalette.card, in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.24))
            }
            .overlay(alignment: .bottom) {
                if focusedTarget.wrappedValue == .composer {
                    TeamsPalette.brand.frame(height: 2)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .frame(maxWidth: 920)
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    private func choose(_ person: Mention) {
        workspace.insertMention(person, in: chatID)
        focusedTarget.wrappedValue = .composer
    }

    private func mentionOptions(_ people: [Mention]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if people.isEmpty {
                Text(rosterError ?? (candidates == nil ? "Loading people…" : "No matching people"))
                    .foregroundStyle(.secondary).font(.callout).padding(6)
            }
            ForEach(Array(people.enumerated()), id: \.element.id) { index, person in
                Button {
                    choose(person)
                } label: {
                    HStack {
                        ProfileAvatar(workspace: workspace, userID: person.userID, name: person.displayName, size: 24)
                        Text(person.displayName).lineLimit(1)
                        Spacer()
                        if selected == index { Image(systemName: "return").foregroundStyle(.secondary) }
                    }
                    .padding(6)
                    .background(selected == index ? TeamsPalette.brandTint : .clear, in: RoundedRectangle(cornerRadius: 5))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(TeamsPalette.card, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(TeamsPalette.cardBorder))
        .task {
            guard candidates == nil else { return }
            rosterError = nil
            do {
                let people = try await workspace.mentionCandidates(in: chatID)
                if !Task.isCancelled { candidates = people }
            } catch {
                if !Task.isCancelled { rosterError = error.localizedDescription }
            }
        }
    }
}
