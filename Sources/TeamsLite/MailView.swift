import SwiftUI
import TeamsLiteCore

struct MailView: View {
    @Bindable var workspace: AccountWorkspace

    @State private var composeDraft: IdentifiedDraft?
    @State private var confirmRead = false

    var body: some View {
        if !workspace.supportsMail {
            ContentUnavailableView(
                "Company Mail Not Enabled",
                systemImage: "envelope.badge.shield.half.filled",
                description: Text("Reconnect this account with Mail access (Mail.Read or Mail.ReadWrite + Mail.Send) to read and manage company emails.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(TeamsPalette.canvas)
        } else {
            HStack(spacing: 0) {
                mailListPane
                    .frame(width: 330)

                Divider()

                mailReadingPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(TeamsPalette.canvas)
            .task {
                if !workspace.mailLoaded { await workspace.loadMail() }
            }
            .sheet(item: $composeDraft) { item in
                MailComposeSheet(workspace: workspace, draft: item.draft)
            }
        }
    }

    private var mailListPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Mail")
                    .font(.system(size: 16, weight: .bold))
                Spacer()
                if workspace.isLoadingMail || workspace.isMarkingMailRead { ProgressView().controlSize(.small) }
                if workspace.canEditMail {
                    let unread = workspace.unreadMailIDs
                    let folder = workspace.selectedMailFolderID
                    Button("Read all", systemImage: "checkmark.circle") { confirmRead = true }
                        .buttonStyle(.plain).foregroundStyle(TeamsPalette.brand)
                        .disabled(unread.isEmpty || workspace.isMarkingMailRead || workspace.isLoadingMailFolder)
                        .help("Mark all loaded mail in this folder as read")
                        .alert("Mark \(unread.count) messages as read?", isPresented: $confirmRead) {
                            Button("Mark as read") {
                                Task { await workspace.markMailRead(unread, in: folder) }
                            }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("All loaded mail in \(workspace.selectedMailFolder?.displayName ?? "this folder") · \(workspace.profile.displayName), including filtered messages.")
                        }
                }
                Button {
                    composeDraft = IdentifiedDraft(draft: MailComposeDraft())
                } label: {
                    Label("New mail", systemImage: "square.and.pencil")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(TeamsPalette.brand)
                .controlSize(.small)
                .disabled(!workspace.canSendMail)
            }
            .padding(.horizontal, 14)
            .frame(height: 50)
            .background(TeamsPalette.card)

            Divider()

            if let error = workspace.mailErrorMessage {
                VStack(alignment: .leading, spacing: 6) {
                    Text(error).font(.callout).textSelection(.enabled)
                    Button("Retry") { Task { await workspace.loadMail() } }
                        .disabled(workspace.isLoadingMail)
                }
                .padding(10)
            }

            Menu {
                ForEach(workspace.mailFolders) { folder in
                    Button { workspace.selectMailFolder(folder.id) } label: {
                        Label(folderTitle(folder), systemImage: folder.id == workspace.selectedMailFolderID ? "checkmark" : folder.kind.symbolName)
                    }
                }
            } label: {
                if let folder = workspace.selectedMailFolder {
                    Label(folderTitle(folder), systemImage: folder.kind.symbolName)
                } else {
                    Text("Folders")
                }
            }
            .disabled(workspace.mailFolders.isEmpty)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            VStack(spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Filter this folder", text: $workspace.mailSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.callout)
                    if !workspace.mailSearchQuery.isEmpty {
                        Button { workspace.mailSearchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(TeamsPalette.card, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(TeamsPalette.cardBorder, lineWidth: 1))

                Picker("Filter", selection: $workspace.mailFilter) {
                    ForEach(MailFilter.allCases) { filter in
                        Text(filter.title).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .background(TeamsPalette.sidebar)

            Divider()

            ScrollView {
                LazyVStack(spacing: 3) {
                    let messages = workspace.filteredMailMessages
                    if messages.isEmpty && !workspace.isLoadingMail && !workspace.isLoadingMailFolder {
                        ContentUnavailableView("No messages", systemImage: "tray")
                    }
                    ForEach(messages) { mailRow($0) }
                    if workspace.isLoadingMailFolder {
                        ProgressView().controlSize(.small).padding(8)
                    } else if workspace.hasOlderMail {
                        Button("Load older messages") { Task { await workspace.loadOlderMail() } }
                            .buttonStyle(.borderless).padding(8)
                    }
                }
                .padding(8)
            }
            .id(workspace.selectedMailFolderID)
        }
        .background(TeamsPalette.sidebar)
    }

    private func folderTitle(_ folder: MailFolder) -> String {
        folder.unreadCount == 0 ? folder.displayName : "\(folder.displayName) (\(folder.unreadCount))"
    }

    private func mailRow(_ message: MailMessage) -> some View {
        let isSelected = workspace.selectedMailID == message.messageID
        let sent = workspace.selectedMailFolder?.kind == .sent
        let displayName = sent ? message.to.map(\.displayText).joined(separator: ", ") : message.from.displayText
        return Button {
            workspace.selectMail(message.messageID)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(message.isRead ? Color.clear : TeamsPalette.brand)
                    .frame(width: 3, height: 48)

                ProfileAvatar(
                    workspace: workspace,
                    userID: workspace.contactID(for: sent ? message.to.first?.address : message.from.address),
                    name: displayName, size: 28
                )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(displayName)
                            .font(.system(size: 12.5, weight: message.isRead ? .medium : .bold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if message.importance == .high {
                            Image(systemName: "exclamationmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.red)
                        }
                        if message.hasAttachments {
                            Image(systemName: "paperclip")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        if message.isFlagged {
                            Image(systemName: "flag.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.orange)
                        }
                        Text(Calendar.current.isDateInToday(message.receivedAt)
                             ? message.receivedAt.formatted(date: .omitted, time: .shortened)
                             : message.receivedAt.formatted(.dateTime.day().month(.abbreviated)))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }

                    Text(message.subject)
                        .font(.system(size: 12.5, weight: message.isRead ? .regular : .semibold))
                        .foregroundStyle(message.isRead ? .primary : TeamsPalette.brand)
                        .lineLimit(1)

                    Text(message.bodyPreview)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? TeamsPalette.card : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isSelected ? TeamsPalette.cardBorder : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var mailReadingPane: some View {
        if let mail = workspace.selectedMailMessage {
            VStack(spacing: 0) {
                HStack(spacing: 16) {
                    Button {
                        composeDraft = IdentifiedDraft(draft: .reply(to: mail))
                    } label: {
                        Label("Reply", systemImage: "arrowshape.turn.up.left")
                    }
                    .help("Reply")
                    .disabled(!workspace.canSendMail)

                    Button {
                        composeDraft = IdentifiedDraft(draft: .reply(to: mail, replyAll: true, currentUserEmail: workspace.profile.userEmail))
                    } label: {
                        Label("Reply All", systemImage: "arrowshape.turn.up.left.2")
                    }
                    .help("Reply All")
                    .disabled(!workspace.canSendMail)

                    Button {
                        composeDraft = IdentifiedDraft(draft: .forward(mail))
                    } label: {
                        Label("Forward", systemImage: "arrowshape.turn.up.right")
                    }
                    .help("Forward")
                    .disabled(!workspace.canSendMail)

                    Divider().frame(height: 16)

                    Button {
                        workspace.setMailRead(mail.messageID, isRead: !mail.isRead)
                    } label: {
                        Label(mail.isRead ? "Mark Unread" : "Mark Read", systemImage: mail.isRead ? "envelope.badge" : "envelope.open")
                    }
                    .help(mail.isRead ? "Mark Unread" : "Mark Read")
                    .disabled(!workspace.canEditMail)

                    Button {
                        workspace.toggleMailFlag(mail.messageID)
                    } label: {
                        Label(mail.isFlagged ? "Unflag" : "Flag", systemImage: mail.isFlagged ? "flag.slash" : "flag")
                    }
                    .help(mail.isFlagged ? "Unflag" : "Flag")
                    .disabled(!workspace.canEditMail)

                    Button {
                        Task { await workspace.archiveMail(mail.messageID) }
                    } label: {
                        Label("Archive", systemImage: "archivebox")
                    }
                    .help("Archive")
                    .disabled(!workspace.canEditMail || workspace.selectedMailFolder?.kind == .archive)

                    Menu {
                        ForEach(workspace.mailFolders.filter { $0.id != mail.folderID }) { folder in
                            Button {
                                Task { await workspace.moveMail(mail.messageID, to: folder.id) }
                            } label: {
                                Label(folder.displayName, systemImage: folder.kind.symbolName)
                            }
                        }
                    } label: {
                        Label("Move", systemImage: "folder")
                    }
                    .menuStyle(.borderlessButton)
                    .help("Move")
                    .fixedSize()
                    .disabled(!workspace.canEditMail)

                    Button(role: .destructive) {
                        Task { await workspace.deleteMail(mail.messageID) }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .disabled(!workspace.canEditMail)
                    .help("Delete")

                    Spacer()
                }
                .buttonStyle(.borderless)
                .labelStyle(.iconOnly)
                .font(.system(size: 14, weight: .medium))
                .padding(.horizontal, 16)
                .frame(height: 50)
                .background(TeamsPalette.card)

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(alignment: .top, spacing: 8) {
                            Text(mail.subject)
                                .font(.system(size: 18, weight: .bold))
                                .textSelection(.enabled)
                            Spacer()
                            if mail.importance == .high {
                                Text("High importance")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.red)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.red.opacity(0.12), in: Capsule())
                            }
                        }

                        HStack(alignment: .top, spacing: 10) {
                            ProfileAvatar(workspace: workspace, userID: workspace.contactID(for: mail.from.address),
                                          name: mail.from.displayText, size: 36)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(mail.from.displayText)
                                        .font(.system(size: 13.5, weight: .semibold))
                                    Text("<\(mail.from.address)>")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text(mail.receivedAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                if !mail.to.isEmpty {
                                    Text("To: \(mail.to.map(\.displayText).joined(separator: ", "))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                if !mail.cc.isEmpty {
                                    Text("Cc: \(mail.cc.map(\.displayText).joined(separator: ", "))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        Divider()

                        Text(mail.readableBody)
                            .font(.system(size: 13.5))
                            .lineSpacing(4)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(20)
                    .background(TeamsPalette.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(TeamsPalette.cardBorder, lineWidth: 1))
                    .padding(18)
                }
                .id(mail.id)
            }
        } else {
            ContentUnavailableView(
                "Select an Email",
                systemImage: "envelope.open",
                description: Text("Choose a message from the list to read, reply, flag, or archive.")
            )
        }
    }
}

private struct IdentifiedDraft: Identifiable {
    let id = UUID()
    let draft: MailComposeDraft
}

private struct MailComposeSheet: View {
    let workspace: AccountWorkspace
    @State var draft: MailComposeDraft
    @Environment(\.dismiss) private var dismiss
    @State private var isSending = false
    @State private var sendError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(draft.replyToMessageID == nil ? "New Mail" : "Reply")
                    .font(.title3.weight(.semibold))
                Spacer()
                HStack(spacing: 5) {
                    Circle().fill(workspace.profile.badgeTone.color).frame(width: 7, height: 7)
                    Text("From: \(workspace.profile.userDisplayName) · \(workspace.profile.displayName)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }

            Form {
                TextField("To", text: $draft.to)
                TextField("Cc", text: $draft.cc)
                TextField("Subject", text: $draft.subject)
            }
            .formStyle(.grouped)
            .disabled(isSending)

            TextEditor(text: $draft.body)
                .font(.body)
                .disabled(isSending)
                .frame(minHeight: 180)
                .padding(6)
                .background(TeamsPalette.card, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(TeamsPalette.cardBorder, lineWidth: 1))

            if let sendError {
                Text(sendError).font(.callout).foregroundStyle(.red).textSelection(.enabled)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSending)
                Button("Send") {
                    guard !isSending else { return }
                    isSending = true
                    sendError = nil
                    Task { @MainActor in
                        let sent = await workspace.sendMail(draft)
                        isSending = false
                        if sent != nil { dismiss() }
                        else { sendError = workspace.mailErrorMessage ?? "Could not send this message." }
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(TeamsPalette.brand)
                .keyboardShortcut(.defaultAction)
                .disabled(!draft.canSend || !workspace.canSendMail || isSending)
            }
        }
        .padding(20)
        .frame(width: 540)
        .interactiveDismissDisabled(isSending)
    }
}
