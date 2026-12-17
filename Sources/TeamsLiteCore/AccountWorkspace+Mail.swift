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
        let query = mailSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return mailMessages(in: selectedMailFolderID).filter { message in
            if mailFilter == .unread && message.isRead { return false }
            if mailFilter == .flagged && !message.isFlagged { return false }
            return query.isEmpty || message.matches(query)
        }
    }

    var selectedMailMessage: MailMessage? {
        mailByFolder[selectedMailFolderID]?.first { $0.messageID == selectedMailID }
    }

    func mailMessages(in folderID: MailFolderID) -> [MailMessage] {
        mailByFolder[folderID] ?? []
    }

    var hasOlderMail: Bool { mailNextPage[selectedMailFolderID] != nil }
    var isLoadingMailFolder: Bool { loadingFolders.contains(selectedMailFolderID) }

    func loadMail() async {
        guard !isSignedOut, supportsMail, !isLoadingMail else { return }
        let generation = sessionGeneration
        isLoadingMail = true
        defer { isLoadingMail = false }

        do {
            let folders = try await service.listMailFolders(accountID: accountID, sessionGeneration: generation)
            guard !Task.isCancelled, !isSignedOut, sessionGeneration == generation else { return }
            mailFolders = folders.filter { $0.accountID == accountID }
            if selectedMailFolder == nil {
                selectedMailFolderID = mailFolders.first(where: { $0.kind == .inbox })?.id ?? mailFolders.first?.id ?? .inbox
            }
            for id in isDemoService ? mailFolders.map(\.id) : [selectedMailFolderID] {
                await loadMailPage(in: id)
            }
        } catch {
            handleMailError(error, generation: generation)
        }
    }

    func selectMailFolder(_ folderID: MailFolderID) {
        guard !isSignedOut, mailFolders.contains(where: { $0.id == folderID }) else { return }
        selectedMailFolderID = folderID
        selectedMailID = mailByFolder[folderID]?.first?.messageID
        if mailByFolder[folderID] == nil, supportsMail {
            Task { await loadMailPage(in: folderID) }
        }
    }

    func loadOlderMail() async {
        guard let next = mailNextPage[selectedMailFolderID] else { return }
        await loadMailPage(in: selectedMailFolderID, next: next)
    }

    private func loadMailPage(in folder: MailFolderID, next: URL? = nil) async {
        guard !isSignedOut, loadingFolders.insert(folder).inserted else { return }
        defer { loadingFolders.remove(folder) }
        let generation = sessionGeneration
        do {
            let page = try await service.listMailMessages(
                accountID: accountID, sessionGeneration: generation, folderID: folder, nextPage: next
            )
            guard !Task.isCancelled, !isSignedOut, sessionGeneration == generation else { return }
            var messages = next == nil ? [] : mailMessages(in: folder)
            var seen = Set(messages.map(\.messageID))
            messages += page.messages.filter { $0.key.accountID == accountID && seen.insert($0.messageID).inserted }
            mailByFolder[folder] = messages
            mailNextPage[folder] = page.nextPage
            if folder == selectedMailFolderID {
                if selectedMailMessage == nil { selectedMailID = messages.first?.messageID }
                mailErrorMessage = nil
                mailLoaded = true
            }
            persistCacheIfConfigured()
        } catch {
            if folder == selectedMailFolderID { handleMailError(error, generation: generation) }
        }
    }

    func selectMail(_ messageID: MailMessageID) {
        guard !isSignedOut else { return }
        selectedMailID = messageID
        if selectedMailMessage?.isRead == false { setMailRead(messageID, isRead: true) }
    }

    @discardableResult
    func setMailRead(_ messageID: MailMessageID, isRead: Bool) -> Task<Bool, Never>? {
        updateMail(messageID, field: \.isRead, to: isRead)
    }

    var unreadMailIDs: [MailMessageID] {
        mailMessages(in: selectedMailFolderID).compactMap { $0.isRead ? nil : $0.messageID }
    }

    func markMailRead(_ ids: [MailMessageID], in folder: MailFolderID) async {
        guard !isSignedOut, canEditMail, !isMarkingMailRead else { return }
        isMarkingMailRead = true
        defer {
            isMarkingMailRead = false
            persistCacheIfConfigured()
        }
        for id in ids {
            guard !Task.isCancelled, !isSignedOut else { return }
            guard mailByFolder[folder]?.contains(where: { $0.messageID == id && !$0.isRead }) == true,
                  let update = updateMail(id, field: \.isRead, to: true, persist: false) else { continue }
            if await !update.value { return }
        }
    }

    @discardableResult
    func toggleMailFlag(_ messageID: MailMessageID) -> Task<Bool, Never>? {
        guard let (folder, index) = locateMail(messageID), let message = mailByFolder[folder]?[index] else { return nil }
        return updateMail(messageID, field: \.isFlagged, to: !message.isFlagged)
    }

    private func updateMail(
        _ id: MailMessageID, field: WritableKeyPath<MailMessage, Bool>, to value: Bool, persist: Bool = true
    ) -> Task<Bool, Never>? {
        guard !isSignedOut, canEditMail, let (folder, index) = locateMail(id),
              mailByFolder[folder]?[index][keyPath: field] != value else { return nil }

        let generation = sessionGeneration
        let taskID = UUID()
        let task = Task<Bool, Never> {
            defer { activeTasks[taskID] = nil }
            do {
                let updated: MailMessage
                if field == \.isRead {
                    updated = try await service.setMailRead(
                        accountID: accountID, sessionGeneration: generation, messageID: id, isRead: value
                    )
                } else {
                    updated = try await service.setMailFlagged(
                        accountID: accountID, sessionGeneration: generation, messageID: id, isFlagged: value
                    )
                }
                guard !isSignedOut, sessionGeneration == generation, updated.key.accountID == accountID,
                      updated.messageID == id, let (folder, index) = locateMail(id) else { return false }
                if field == \.isRead, mailByFolder[folder]?[index].isRead != value {
                    adjustMailCounts(in: folder, unread: value ? -1 : 1)
                }
                mailByFolder[folder]?[index][keyPath: field] = value
                mailErrorMessage = nil
                if persist { persistCacheIfConfigured() }
                return true
            } catch {
                handleMailError(error, generation: generation)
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
            mailByFolder[folder]?.removeAll { $0.messageID == messageID }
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
                // Graph returns no sent ID. Wait for Sent Items.
                mailByFolder[sentFolderID] = nil
                mailNextPage[sentFolderID] = nil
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
            for msg in messages where msg.matches(trimmed) {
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
