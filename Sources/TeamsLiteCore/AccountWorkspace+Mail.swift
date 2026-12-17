import Foundation

public extension AccountWorkspace {
    var totalUnreadMailCount: Int {
        if let inbox = mailFolders.first(where: { $0.kind == .inbox }) {
            return inbox.unreadCount
        }
        return (mailByFolder[.inbox] ?? []).filter { !$0.isRead }.count
    }

    var selectedMailFolder: MailFolder? {
        mailFolders.first { $0.id == selectedMailFolderID }
    }

    var filteredMailMessages: [MailMessage] {
        let base = mailByFolder[selectedMailFolderID] ?? []
        let trimmedQuery = mailSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return base.filter { msg in
            switch mailFilter {
            case .all: break
            case .unread: guard !msg.isRead else { return false }
            case .flagged: guard msg.isFlagged else { return false }
            }
            guard !trimmedQuery.isEmpty else { return true }
            return msg.subject.localizedCaseInsensitiveContains(trimmedQuery) ||
                msg.from.displayText.localizedCaseInsensitiveContains(trimmedQuery) ||
                msg.from.address.localizedCaseInsensitiveContains(trimmedQuery) ||
                msg.bodyText.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    var selectedMailMessage: MailMessage? {
        guard let selectedMailID else { return nil }
        if let hit = mailByFolder[selectedMailFolderID]?.first(where: { $0.messageID == selectedMailID }) {
            return hit
        }
        for list in mailByFolder.values {
            if let hit = list.first(where: { $0.messageID == selectedMailID }) {
                return hit
            }
        }
        return nil
    }

    func mailMessages(in folderID: MailFolderID) -> [MailMessage] {
        mailByFolder[folderID] ?? []
    }

    func loadMail() async {
        guard !isSignedOut, supportsMail else { return }
        let targetGeneration = sessionGeneration
        isLoadingMail = true
        defer { isLoadingMail = false }

        do {
            let folders = try await service.listMailFolders(
                accountID: accountID,
                sessionGeneration: targetGeneration
            )
            guard !Task.isCancelled, !isSignedOut, sessionGeneration == targetGeneration else { return }
            mailFolders = folders.filter { $0.accountID == accountID }

            let initialFolder = mailFolders.first(where: { $0.id == selectedMailFolderID })?.id
                ?? mailFolders.first(where: { $0.kind == .inbox })?.id
                ?? mailFolders.first?.id
                ?? .inbox
            selectedMailFolderID = initialFolder

            // Load Inbox and any cached/standard folders for fast local search in demo, or selected folder on Graph.
            let foldersToLoad = isDemoService ? mailFolders.map(\.id) : [initialFolder]
            for folderID in foldersToLoad {
                let messages = try await service.listMailMessages(
                    accountID: accountID,
                    sessionGeneration: targetGeneration,
                    folderID: folderID,
                    limit: 50
                )
                guard !Task.isCancelled, !isSignedOut, sessionGeneration == targetGeneration else { return }
                mailByFolder[folderID] = messages.filter { $0.key.accountID == accountID }
            }

            mailLoaded = true
            mailErrorMessage = nil
            if selectedMailMessage == nil {
                selectedMailID = mailByFolder[selectedMailFolderID]?.first?.messageID
            }
            persistCacheIfConfigured()
        } catch {
            handleMailError(error, generation: targetGeneration)
        }
    }

    func selectMailFolder(_ folderID: MailFolderID) {
        guard !isSignedOut else { return }
        selectedMailFolderID = folderID
        selectedMailID = mailByFolder[folderID]?.first?.messageID

        if mailByFolder[folderID] == nil, supportsMail {
            let targetGeneration = sessionGeneration
            let taskID = UUID()
            activeTasks[taskID] = Task { [weak self] in
                guard let self else { return false }
                defer { self.activeTasks[taskID] = nil }
                do {
                    let messages = try await self.service.listMailMessages(
                        accountID: self.accountID,
                        sessionGeneration: targetGeneration,
                        folderID: folderID,
                        limit: 50
                    )
                    guard !self.isSignedOut, self.sessionGeneration == targetGeneration else { return false }
                    self.mailByFolder[folderID] = messages.filter { $0.key.accountID == self.accountID }
                    if self.selectedMailFolderID == folderID, self.selectedMailID == nil {
                        self.selectedMailID = self.mailByFolder[folderID]?.first?.messageID
                    }
                    self.mailErrorMessage = nil
                    self.persistCacheIfConfigured()
                    return true
                } catch {
                    self.handleMailError(error, generation: targetGeneration)
                    return false
                }
            }
        }
    }

    func selectMail(_ messageID: MailMessageID) {
        guard !isSignedOut else { return }
        selectedMailID = messageID
        if let msg = selectedMailMessage, !msg.isRead, canEditMail {
            setMailRead(messageID, isRead: true)
        }
    }

    @discardableResult
    func setMailRead(_ messageID: MailMessageID, isRead: Bool) -> Task<Bool, Never>? {
        guard !isSignedOut, canEditMail, let (folderID, index) = locateMail(messageID) else { return nil }
        let targetGeneration = sessionGeneration
        let previous = mailByFolder[folderID]?[index].isRead ?? isRead
        mailByFolder[folderID]?[index].isRead = isRead
        let unreadDelta = previous == isRead ? 0 : (isRead ? -1 : 1)
        adjustMailCounts(in: folderID, unread: unreadDelta)

        let taskID = UUID()
        let task = Task<Bool, Never> { [weak self] in
            guard let self else { return false }
            defer { self.activeTasks[taskID] = nil }
            do {
                let updated = try await self.service.setMailRead(
                    accountID: self.accountID,
                    sessionGeneration: targetGeneration,
                    messageID: messageID,
                    isRead: isRead
                )
                guard !self.isSignedOut, self.sessionGeneration == targetGeneration else { return false }
                guard updated.key.accountID == self.accountID, updated.messageID == messageID else { return false }
                self.mailErrorMessage = nil
                self.persistCacheIfConfigured()
                return true
            } catch is CancellationError {
                return false
            } catch {
                guard !self.isSignedOut, self.sessionGeneration == targetGeneration else { return false }
                if let (f, idx) = self.locateMail(messageID) {
                    self.mailByFolder[f]?[idx].isRead = previous
                    self.adjustMailCounts(in: f, unread: -unreadDelta)
                }
                self.handleMailError(error, generation: targetGeneration)
                return false
            }
        }
        activeTasks[taskID] = task
        return task
    }

    @discardableResult
    func toggleMailFlag(_ messageID: MailMessageID) -> Task<Bool, Never>? {
        guard !isSignedOut, canEditMail, let (folderID, index) = locateMail(messageID),
              let current = mailByFolder[folderID]?[index]
        else { return nil }

        let targetGeneration = sessionGeneration
        let nextFlag = !current.isFlagged
        mailByFolder[folderID]?[index].isFlagged = nextFlag

        let taskID = UUID()
        let task = Task<Bool, Never> { [weak self] in
            guard let self else { return false }
            defer { self.activeTasks[taskID] = nil }
            do {
                let updated = try await self.service.setMailFlagged(
                    accountID: self.accountID,
                    sessionGeneration: targetGeneration,
                    messageID: messageID,
                    isFlagged: nextFlag
                )
                guard !self.isSignedOut, self.sessionGeneration == targetGeneration else { return false }
                guard updated.key.accountID == self.accountID, updated.messageID == messageID else { return false }
                self.mailErrorMessage = nil
                self.persistCacheIfConfigured()
                return true
            } catch is CancellationError {
                return false
            } catch {
                guard !self.isSignedOut, self.sessionGeneration == targetGeneration else { return false }
                if let (f, idx) = self.locateMail(messageID) {
                    self.mailByFolder[f]?[idx].isFlagged = !nextFlag
                }
                self.handleMailError(error, generation: targetGeneration)
                return false
            }
        }
        activeTasks[taskID] = task
        return task
    }

    @discardableResult
    func moveMail(_ messageID: MailMessageID, to targetFolderID: MailFolderID) async -> Bool {
        guard !isSignedOut, canEditMail, let (sourceFolderID, index) = locateMail(messageID),
              sourceFolderID != targetFolderID
        else { return false }

        let targetGeneration = sessionGeneration
        let original = mailByFolder[sourceFolderID]?[index]

        do {
            let moved = try await service.moveMailMessage(
                accountID: accountID,
                sessionGeneration: targetGeneration,
                messageID: messageID,
                toFolderID: targetFolderID
            )
            guard !isSignedOut, sessionGeneration == targetGeneration, moved.key.accountID == accountID else { return false }
            mailByFolder[sourceFolderID]?.removeAll { $0.messageID == messageID }
            // A move can return a new ID and resolve a well-known folder alias to an opaque ID.
            // Leave uncached folders unloaded so their first selection still fetches the other items.
            let destination = moved.folderID
            mailByFolder[destination]?.removeAll { $0.messageID == moved.messageID }
            mailByFolder[destination]?.insert(moved, at: 0)
            if selectedMailID == messageID && selectedMailFolderID == sourceFolderID {
                selectedMailID = mailByFolder[sourceFolderID]?.first?.messageID
            }
            adjustMailCounts(in: sourceFolderID, total: -1, unread: original?.isRead == false ? -1 : 0)
            adjustMailCounts(in: destination, total: 1, unread: moved.isRead ? 0 : 1)
            mailErrorMessage = nil
            persistCacheIfConfigured()
            return true
        } catch {
            handleMailError(error, generation: targetGeneration)
            return false
        }
    }

    @discardableResult
    func archiveMail(_ messageID: MailMessageID) async -> Bool {
        let archiveFolderID = mailFolders.first(where: { $0.kind == .archive })?.id ?? .archive
        return await moveMail(messageID, to: archiveFolderID)
    }

    @discardableResult
    func deleteMail(_ messageID: MailMessageID) async -> Bool {
        guard !isSignedOut, canEditMail, let (folder, index) = locateMail(messageID) else { return false }
        let unread = mailByFolder[folder]?[index].isRead == false
        let targetGeneration = sessionGeneration
        do {
            try await service.deleteMailMessage(
                accountID: accountID,
                sessionGeneration: targetGeneration,
                messageID: messageID
            )
            guard !isSignedOut, sessionGeneration == targetGeneration else { return false }
            for folderID in mailByFolder.keys {
                mailByFolder[folderID]?.removeAll { $0.messageID == messageID }
            }
            if selectedMailID == messageID {
                selectedMailID = mailByFolder[selectedMailFolderID]?.first?.messageID
            }
            adjustMailCounts(in: folder, total: -1, unread: unread ? -1 : 0)
            mailErrorMessage = nil
            persistCacheIfConfigured()
            return true
        } catch {
            handleMailError(error, generation: targetGeneration)
            return false
        }
    }

    @discardableResult
    func sendMail(_ draft: MailComposeDraft) async -> MailMessage? {
        guard !isSignedOut, canSendMail, draft.canSend else { return nil }
        let targetGeneration = sessionGeneration
        let command = SendMailCommand(
            accountID: accountID,
            sessionGeneration: targetGeneration,
            to: draft.recipientAddresses,
            cc: draft.ccAddresses,
            subject: draft.subject.trimmingCharacters(in: .whitespacesAndNewlines),
            body: draft.body,
            replyToMessageID: draft.replyToMessageID
        )

        do {
            let sent = try await service.sendMail(command)
            guard !isSignedOut, sessionGeneration == targetGeneration, sent.key.accountID == accountID else { return nil }
            let sentFolderID = mailFolders.first(where: { $0.kind == .sent })?.id ?? .sent
            if isDemoService {
                mailByFolder[sentFolderID, default: []].insert(sent, at: 0)
            } else {
                // Graph accepts mail asynchronously and returns no message ID. Only expose real Sent Items.
                mailByFolder[sentFolderID] = nil
                if selectedMailFolderID == sentFolderID { selectMailFolder(sentFolderID) }
            }
            adjustMailCounts(in: sentFolderID, total: 1)
            mailErrorMessage = nil
            persistCacheIfConfigured()
            return sent
        } catch {
            handleMailError(error, generation: targetGeneration)
            return nil
        }
    }

    func searchMail(matching query: String, limit: Int = 50) -> [MailSearchResult] {
        guard !isSignedOut else { return [] }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }

        var results: [MailSearchResult] = []
        for (folderID, messages) in mailByFolder {
            for msg in messages {
                guard msg.subject.localizedCaseInsensitiveContains(trimmed) ||
                      msg.from.displayText.localizedCaseInsensitiveContains(trimmed) ||
                      msg.from.address.localizedCaseInsensitiveContains(trimmed) ||
                      msg.bodyText.localizedCaseInsensitiveContains(trimmed)
                else { continue }
                results.append(MailSearchResult(
                    id: msg.key,
                    accountID: accountID,
                    sessionGeneration: sessionGeneration,
                    accountName: profile.displayName,
                    folderID: folderID,
                    messageID: msg.messageID,
                    subject: msg.subject,
                    senderName: msg.from.displayText,
                    preview: msg.bodyPreview,
                    receivedAt: msg.receivedAt
                ))
            }
        }
        results.sort(by: MailSearchResult.newestFirst)
        return Array(results.prefix(limit))
    }

    // MARK: - Internal Helpers

    private func handleMailError(_ error: Error, generation: SessionGeneration) {
        guard !Task.isCancelled, !(error is CancellationError), !isSignedOut, generation == sessionGeneration else { return }
        mailErrorMessage = error.localizedDescription
    }

    // The cached page can contain fewer messages than the server's folder totals.
    private func adjustMailCounts(in folderID: MailFolderID, total: Int = 0, unread: Int = 0) {
        guard let idx = mailFolders.firstIndex(where: { $0.id == folderID }) else { return }
        mailFolders[idx].totalCount = max(0, mailFolders[idx].totalCount + total)
        mailFolders[idx].unreadCount = max(0, mailFolders[idx].unreadCount + unread)
    }

    private func locateMail(_ messageID: MailMessageID) -> (MailFolderID, Int)? {
        for (folderID, list) in mailByFolder {
            if let idx = list.firstIndex(where: { $0.messageID == messageID }) {
                return (folderID, idx)
            }
        }
        return nil
    }

}
