import AppKit
import SwiftUI
import TeamsLiteCore

struct NativeTimelineView: NSViewRepresentable {
    let workspace: AccountWorkspace
    let conversation: Conversation
    let snapshot: TimelineSnapshot
    let timelineRevision: UInt64
    let activeReplyRootID: MessageID?
    let highlightedMessageKey: MessageKey?
    let scrollTargetMessageKey: MessageKey?
    let scrollTargetToken: UUID
    let jumpToBottomToken: UUID
    let onReplyInThread: @MainActor (MessageID) -> Void
    let onToggleReaction: @MainActor (String, MessageID) -> Void
    let onOpenMeetingURL: @MainActor (URL) -> Void
    let onScrollAnchorChanged: @MainActor (ChatID, ScrollAnchor) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
        scrollView.borderType = .noBorder
        scrollView.contentView.postsBoundsChangedNotifications = true

        let tableView = NSTableView()
        tableView.headerView = nil
        tableView.backgroundColor = .textBackgroundColor
        tableView.intercellSpacing = NSSize(width: 0, height: 4)
        tableView.selectionHighlightStyle = .none
        tableView.rowSizeStyle = .custom
        tableView.usesAutomaticRowHeights = false
        tableView.style = .plain
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("TimelineColumn"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)

        tableView.delegate = context.coordinator
        tableView.dataSource = context.coordinator

        scrollView.documentView = tableView
        context.coordinator.attach(scrollView: scrollView, tableView: tableView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.update(
            workspace: workspace,
            conversation: conversation,
            snapshot: snapshot,
            timelineRevision: timelineRevision,
            activeReplyRootID: activeReplyRootID,
            highlightedMessageKey: highlightedMessageKey,
            scrollTargetMessageKey: scrollTargetMessageKey,
            scrollTargetToken: scrollTargetToken,
            jumpToBottomToken: jumpToBottomToken,
            onReplyInThread: onReplyInThread,
            onToggleReaction: onToggleReaction,
            onOpenMeetingURL: onOpenMeetingURL,
            onScrollAnchorChanged: onScrollAnchorChanged
        )
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        private weak var scrollView: NSScrollView?
        private weak var tableView: NSTableView?

        private var accountID: AccountID?
        private var chatID: ChatID?
        private var conversationKind: ConversationKind = .direct
        private var currentUserID: UserID = UserID("")
        private var toneColor: NSColor = .controlAccentColor
        private var accountDisplayName: String = ""
        private var snapshot: TimelineSnapshot = .empty
        private var lastRevision: UInt64 = 0
        private var activeReplyRootID: MessageID?
        private var highlightedMessageKey: MessageKey?
        private var lastScrollTargetToken: UUID?
        private var lastJumpToBottomToken: UUID?
        private var lastReportedAnchor: ScrollAnchor?
        private var isProgrammaticScroll: Bool = false

        private var onReplyInThread: (@MainActor (MessageID) -> Void)?
        private var onToggleReaction: (@MainActor (String, MessageID) -> Void)?
        private var onOpenMeetingURL: (@MainActor (URL) -> Void)?
        private var onScrollAnchorChanged: (@MainActor (ChatID, ScrollAnchor) -> Void)?

        private struct HeightCacheKey: Hashable {
            let messageKey: MessageKey
            let isReply: Bool
            let hasReactions: Bool
            let hasMeetingLink: Bool
            let widthBucket: Int
        }

        private var heightCache: [HeightCacheKey: CGFloat] = [:]
        private var lastTableWidthBucket: Int = 0

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        func attach(scrollView: NSScrollView, tableView: NSTableView) {
            self.scrollView = scrollView
            self.tableView = tableView
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleBoundsDidChange(_:)),
                name: NSView.boundsDidChangeNotification,
                object: scrollView.contentView
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleFrameDidChange(_:)),
                name: NSView.frameDidChangeNotification,
                object: scrollView
            )
            scrollView.postsFrameChangedNotifications = true
        }

        func update(
            workspace: AccountWorkspace,
            conversation: Conversation,
            snapshot: TimelineSnapshot,
            timelineRevision: UInt64,
            activeReplyRootID: MessageID?,
            highlightedMessageKey: MessageKey?,
            scrollTargetMessageKey: MessageKey?,
            scrollTargetToken: UUID,
            jumpToBottomToken: UUID,
            onReplyInThread: @escaping @MainActor (MessageID) -> Void,
            onToggleReaction: @escaping @MainActor (String, MessageID) -> Void,
            onOpenMeetingURL: @escaping @MainActor (URL) -> Void,
            onScrollAnchorChanged: @escaping @MainActor (ChatID, ScrollAnchor) -> Void
        ) {
            self.onReplyInThread = onReplyInThread
            self.onToggleReaction = onToggleReaction
            self.onOpenMeetingURL = onOpenMeetingURL
            self.onScrollAnchorChanged = onScrollAnchorChanged

            let switchedConversation = (self.accountID != workspace.accountID || self.chatID != conversation.chatID)
            let previousRowCount = self.snapshot.rows.count
            let previousFirstMessageID = self.snapshot.rows.first?.message.messageID
            let previousDocHeight = tableView?.frame.height ?? 0
            let revisionChanged = self.lastRevision != timelineRevision
            let replyHighlightChanged = self.activeReplyRootID != activeReplyRootID || self.highlightedMessageKey != highlightedMessageKey
            let newScrollTarget = (self.lastScrollTargetToken != scrollTargetToken)
            let newJumpToBottom = (self.lastJumpToBottomToken != jumpToBottomToken)

            let wasAtBottom = isCurrentlyAtBottom()
            let savedOriginY = scrollView?.contentView.bounds.origin.y ?? 0

            self.accountID = workspace.accountID
            self.chatID = conversation.chatID
            self.conversationKind = conversation.kind
            self.currentUserID = workspace.profile.userID
            self.toneColor = workspace.profile.badgeTone.nsColor
            self.accountDisplayName = workspace.profile.displayName
            self.snapshot = snapshot
            self.lastRevision = timelineRevision
            self.activeReplyRootID = activeReplyRootID
            self.highlightedMessageKey = highlightedMessageKey
            self.lastScrollTargetToken = scrollTargetToken
            self.lastJumpToBottomToken = jumpToBottomToken

            guard let tableView else { return }

            if switchedConversation {
                lastReportedAnchor = nil
                isProgrammaticScroll = true
                tableView.reloadData()
                restoreScrollOnConversationSwitch(
                    workspace: workspace,
                    chatID: conversation.chatID,
                    scrollTargetMessageKey: scrollTargetMessageKey
                )
                isProgrammaticScroll = false
                return
            }

            if newJumpToBottom {
                isProgrammaticScroll = true
                if revisionChanged {
                    tableView.reloadData()
                }
                scrollToBottomRow()
                isProgrammaticScroll = false
                return
            }

            if newScrollTarget,
               let target = scrollTargetMessageKey,
               target.accountID == workspace.accountID,
               target.chatID == conversation.chatID,
               let rowIdx = snapshot.rowIndexByMessageID[target.messageID]
            {
                isProgrammaticScroll = true
                if revisionChanged || replyHighlightChanged {
                    tableView.reloadData()
                }
                scrollToRowCentered(rowIdx)
                isProgrammaticScroll = false
                return
            }

            if revisionChanged {
                isProgrammaticScroll = true
                tableView.reloadData()
                if snapshot.rows.count > previousRowCount {
                    let didPrependOlder = previousFirstMessageID != nil &&
                        snapshot.rows.first?.message.messageID != previousFirstMessageID
                    if didPrependOlder, let scrollView {
                        tableView.layoutSubtreeIfNeeded()
                        let deltaHeight = max(0, tableView.frame.height - previousDocHeight)
                        scrollView.contentView.scroll(to: NSPoint(x: 0, y: savedOriginY + deltaHeight))
                        scrollView.reflectScrolledClipView(scrollView.contentView)
                    } else if wasAtBottom {
                        scrollToBottomRow()
                    } else if let scrollView {
                        // Preserve exact reading position without moving viewport.
                        scrollView.contentView.scroll(to: NSPoint(x: 0, y: savedOriginY))
                        scrollView.reflectScrolledClipView(scrollView.contentView)
                    }
                }
                isProgrammaticScroll = false
            } else if replyHighlightChanged {
                let visibleRows = tableView.rows(in: tableView.visibleRect)
                if visibleRows.length > 0 {
                    let indexSet = IndexSet(integersIn: visibleRows.location..<(visibleRows.location + visibleRows.length))
                    tableView.reloadData(forRowIndexes: indexSet, columnIndexes: IndexSet(integer: 0))
                }
            }
        }

        // MARK: - NSTableViewDataSource & Delegate

        func numberOfRows(in tableView: NSTableView) -> Int {
            snapshot.rows.count
        }

        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            guard row >= 0 && row < snapshot.rows.count else { return 56 }
            let item = snapshot.rows[row]
            let width = max(320, tableView.bounds.width)
            let widthBucket = Int(width / 4) * 4

            if heightCache.count > 4096 {
                heightCache.removeAll(keepingCapacity: true)
            }

            let meetingURL = item.meetingURL
            let key = HeightCacheKey(
                messageKey: item.message.key,
                isReply: item.isReply,
                hasReactions: !item.message.reactions.isEmpty,
                hasMeetingLink: meetingURL != nil,
                widthBucket: widthBucket
            )
            if let cached = heightCache[key] {
                return cached
            }

            let horizontalPadding: CGFloat = item.isReply ? 104 : 68
            let textWidth = max(180, width - horizontalPadding)
            let font = item.isReply ? NSFont.systemFont(ofSize: 12.5) : NSFont.systemFont(ofSize: 13.5)
            let rect = (item.message.body as NSString).boundingRect(
                with: NSSize(width: textWidth, height: 4000),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font]
            )

            var total: CGFloat = item.isReply ? 34 : 42
            total += ceil(rect.height)
            if meetingURL != nil {
                total += 30
            }
            if !item.message.reactions.isEmpty {
                total += 28
            }
            let finalHeight = max(item.isReply ? 48 : 58, total)
            heightCache[key] = finalHeight
            return finalHeight
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard row >= 0 && row < snapshot.rows.count else { return nil }
            let item = snapshot.rows[row]
            let identifier = TimelineRowCellView.reuseIdentifier

            let cell: TimelineRowCellView
            if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? TimelineRowCellView {
                cell = reused
            } else {
                cell = TimelineRowCellView(frame: .zero)
                cell.identifier = identifier
            }

            let isReplyingHere = !item.isReply && activeReplyRootID == item.message.messageID
            let isSearchHighlighted = highlightedMessageKey == item.message.key
            let showReplyButton: Bool
            let replyCount: Int
            switch item {
            case .rootMessage(_, let count, _):
                showReplyButton = (conversationKind == .channel || count > 0)
                replyCount = count
            case .threadReply:
                showReplyButton = false
                replyCount = 0
            }

            let meetingURL = item.meetingURL
            cell.configure(
                row: item,
                replyCount: replyCount,
                showReplyButton: showReplyButton,
                isReplyingHere: isReplyingHere,
                isSearchHighlighted: isSearchHighlighted,
                currentUserID: currentUserID,
                toneColor: toneColor,
                accountDisplayName: accountDisplayName,
                meetingURL: meetingURL,
                onReply: { [weak self] messageID in
                    self?.onReplyInThread?(messageID)
                },
                onToggleReaction: { [weak self] emoji, messageID in
                    self?.onToggleReaction?(emoji, messageID)
                },
                onOpenMeeting: { [weak self] url in
                    self?.onOpenMeetingURL?(url)
                }
            )
            return cell
        }

        // MARK: - Scroll Management

        private func isCurrentlyAtBottom() -> Bool {
            guard let scrollView, let documentView = scrollView.documentView else { return true }
            let visibleRect = scrollView.contentView.bounds
            let docHeight = documentView.frame.height
            if docHeight <= visibleRect.height + 1 {
                return true
            }
            let distanceFromBottom = max(0, docHeight - visibleRect.maxY)
            return distanceFromBottom <= 44
        }

        private func restoreScrollOnConversationSwitch(
            workspace: AccountWorkspace,
            chatID: ChatID,
            scrollTargetMessageKey: MessageKey?
        ) {
            guard !snapshot.rows.isEmpty else { return }

            if let target = scrollTargetMessageKey,
               target.accountID == workspace.accountID,
               target.chatID == chatID,
               let rowIdx = snapshot.rowIndexByMessageID[target.messageID]
            {
                scrollToRowCentered(rowIdx)
                return
            }

            if let anchor = workspace.scrollAnchorsByChat[chatID],
               !anchor.isPinnedToBottom,
               let anchorMessageID = anchor.messageID,
               let rowIdx = snapshot.rowIndexByMessageID[anchorMessageID]
            {
                tableView?.scrollRowToVisible(rowIdx)
                return
            }

            scrollToBottomRow()
        }

        private func scrollToBottomRow() {
            guard let tableView, !snapshot.rows.isEmpty else { return }
            tableView.scrollRowToVisible(snapshot.rows.count - 1)
        }

        private func scrollToRowCentered(_ row: Int) {
            guard let tableView, let scrollView, row >= 0 && row < snapshot.rows.count else { return }
            let rowRect = tableView.rect(ofRow: row)
            let visibleHeight = scrollView.contentView.bounds.height
            let targetY = max(0, rowRect.midY - visibleHeight * 0.5)
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: targetY))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }

        @objc private func handleBoundsDidChange(_ notification: Notification) {
            guard !isProgrammaticScroll,
                  let scrollView,
                  let tableView,
                  let chatID,
                  !snapshot.rows.isEmpty
            else {
                return
            }
            let visibleRect = scrollView.contentView.bounds
            let docHeight = tableView.frame.height
            let distanceFromBottom = max(0, Double(docHeight - visibleRect.maxY))
            let isAtBottom = distanceFromBottom <= 44.0

            let visibleRows = tableView.rows(in: visibleRect)
            let topMessageID: MessageID?
            if visibleRows.location >= 0 && visibleRows.location < snapshot.rows.count {
                topMessageID = snapshot.rows[visibleRows.location].message.messageID
            } else {
                topMessageID = snapshot.rows.last?.message.messageID
            }

            let newAnchor = ScrollAnchor(
                messageID: topMessageID,
                offsetFromBottom: isAtBottom ? 0 : distanceFromBottom,
                isPinnedToBottom: isAtBottom
            )
            if lastReportedAnchor?.messageID == newAnchor.messageID &&
               lastReportedAnchor?.isPinnedToBottom == newAnchor.isPinnedToBottom
            {
                return
            }
            lastReportedAnchor = newAnchor

            let callback = onScrollAnchorChanged
            Task { @MainActor in
                callback?(chatID, newAnchor)
            }
        }

        @objc private func handleFrameDidChange(_ notification: Notification) {
            guard let tableView else { return }
            let widthBucket = Int(max(320, tableView.bounds.width) / 4) * 4
            if widthBucket != lastTableWidthBucket {
                lastTableWidthBucket = widthBucket
                heightCache.removeAll(keepingCapacity: true)
                tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<snapshot.rows.count))
            }
        }
    }
}

// MARK: - Reusable Native Cell View

@MainActor
private final class TimelineRowCellView: NSTableCellView {
    static let reuseIdentifier = NSUserInterfaceItemIdentifier("TimelineRowCellView")

    private let senderLabel = NSTextField(labelWithString: "")
    private let timeLabel = NSTextField(labelWithString: "")
    private let bodyLabel = NSTextField(wrappingLabelWithString: "")
    private let replyButton = NSButton(title: "", target: nil, action: nil)
    private let addReactionButton = NSButton(title: "+", target: nil, action: nil)
    private let meetingButton = NSButton(title: "", target: nil, action: nil)
    private let reactionsContainer = NSView()
    private var reactionButtons: [NSButton] = []

    private var isReplyRow: Bool = false
    private var isReplyingHere: Bool = false
    private var isSearchHighlighted: Bool = false
    private var isFromCurrentUser: Bool = false
    private var avatarInitials: String = ""
    private var toneColor: NSColor = .controlAccentColor
    private var currentMessageID: MessageID?
    private var currentMeetingURL: URL?
    private var currentReactions: [MessageReaction] = []
    private var onReply: ((MessageID) -> Void)?
    private var onToggleReaction: ((String, MessageID) -> Void)?
    private var onOpenMeeting: ((URL) -> Void)?

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter
    }()

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        senderLabel.lineBreakMode = .byTruncatingTail
        addSubview(senderLabel)

        timeLabel.textColor = .secondaryLabelColor
        timeLabel.font = NSFont.systemFont(ofSize: 11)
        addSubview(timeLabel)

        bodyLabel.isSelectable = true
        bodyLabel.allowsEditingTextAttributes = false
        bodyLabel.maximumNumberOfLines = 0
        bodyLabel.lineBreakMode = .byWordWrapping
        bodyLabel.textColor = .labelColor
        addSubview(bodyLabel)

        replyButton.isBordered = false
        replyButton.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        replyButton.target = self
        replyButton.action = #selector(handleReplyClicked)
        addSubview(replyButton)

        addReactionButton.isBordered = false
        addReactionButton.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        addReactionButton.toolTip = "Add reaction"
        addReactionButton.setAccessibilityLabel("Add reaction")
        addReactionButton.target = self
        addReactionButton.action = #selector(handleAddReactionClicked)
        addSubview(addReactionButton)

        meetingButton.bezelStyle = .rounded
        meetingButton.controlSize = .small
        meetingButton.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        meetingButton.target = self
        meetingButton.action = #selector(handleMeetingClicked)
        addSubview(meetingButton)

        addSubview(reactionsContainer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        row: TimelineRow,
        replyCount: Int,
        showReplyButton: Bool,
        isReplyingHere: Bool,
        isSearchHighlighted: Bool,
        currentUserID: UserID,
        toneColor: NSColor,
        accountDisplayName: String,
        meetingURL: URL?,
        onReply: @escaping (MessageID) -> Void,
        onToggleReaction: @escaping (String, MessageID) -> Void,
        onOpenMeeting: @escaping (URL) -> Void
    ) {
        let message = row.message
        self.isReplyRow = row.isReply
        self.isReplyingHere = isReplyingHere
        self.isSearchHighlighted = isSearchHighlighted
        self.isFromCurrentUser = message.isFromCurrentUser
        self.toneColor = toneColor
        self.currentMessageID = message.messageID
        self.currentMeetingURL = meetingURL
        self.currentReactions = message.reactions
        self.onReply = onReply
        self.onToggleReaction = onToggleReaction
        self.onOpenMeeting = onOpenMeeting

        self.avatarInitials = message.senderName
            .split(separator: " ")
            .prefix(2)
            .compactMap(\.first)
            .map(String.init)
            .joined()

        senderLabel.stringValue = message.senderName
        senderLabel.font = NSFont.systemFont(ofSize: isReplyRow ? 12 : 13, weight: .semibold)
        senderLabel.textColor = .labelColor

        timeLabel.stringValue = Self.timeFormatter.string(from: message.timestamp)
        timeLabel.font = NSFont.systemFont(ofSize: isReplyRow ? 10.5 : 11)

        bodyLabel.stringValue = message.body
        bodyLabel.font = NSFont.systemFont(ofSize: isReplyRow ? 12.5 : 13.5)

        replyButton.isHidden = !showReplyButton
        if showReplyButton {
            replyButton.title = replyCount == 0 ? "↩ Reply in thread" : "↩ Reply (\(replyCount))"
            replyButton.contentTintColor = isReplyingHere ? toneColor : .secondaryLabelColor
        }

        if meetingURL != nil {
            meetingButton.isHidden = false
            meetingButton.title = "Open meeting in browser · \(accountDisplayName)"
        } else {
            meetingButton.isHidden = true
        }

        configureReactionButtons(
            reactions: message.reactions,
            currentUserID: currentUserID,
            toneColor: toneColor
        )

        needsLayout = true
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let width = bounds.width
        let height = bounds.height
        let outerInsetX: CGFloat = 16

        // Card background & border
        let cardRect = NSRect(
            x: isReplyRow ? outerInsetX + 36 : outerInsetX,
            y: 2,
            width: max(0, width - (isReplyRow ? (outerInsetX * 2 + 36) : (outerInsetX * 2))),
            height: max(0, height - 4)
        )
        let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: 9, yRadius: 9)
        if isSearchHighlighted {
            NSColor.systemYellow.withAlphaComponent(0.18).setFill()
            cardPath.fill()
            NSColor.systemYellow.withAlphaComponent(0.6).setStroke()
            cardPath.lineWidth = 1
            cardPath.stroke()
        } else if isReplyingHere {
            toneColor.withAlphaComponent(0.08).setFill()
            cardPath.fill()
            toneColor.withAlphaComponent(0.35).setStroke()
            cardPath.lineWidth = 1
            cardPath.stroke()
        } else if !isReplyRow {
            NSColor.labelColor.withAlphaComponent(0.025).setFill()
            cardPath.fill()
        }

        // Thread stripe
        if isReplyRow {
            toneColor.withAlphaComponent(0.35).setFill()
            NSRect(x: outerInsetX + 34, y: 0, width: 2, height: height).fill()
        }

        // Avatar circle & initials
        let leftBase: CGFloat = isReplyRow ? (outerInsetX + 44) : (outerInsetX + 10)
        let avatarSize: CGFloat = isReplyRow ? 22 : 28
        let topPad: CGFloat = isReplyRow ? 8 : 11
        let avatarRect = NSRect(x: leftBase, y: topPad, width: avatarSize, height: avatarSize)

        let avatarFill = isFromCurrentUser ? toneColor : NSColor.labelColor.withAlphaComponent(0.1)
        avatarFill.setFill()
        NSBezierPath(ovalIn: avatarRect).fill()

        let initialsAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: isReplyRow ? 9.5 : 11, weight: .semibold),
            .foregroundColor: isFromCurrentUser ? NSColor.white : NSColor.labelColor,
        ]
        let textSize = (avatarInitials as NSString).size(withAttributes: initialsAttrs)
        let textOrigin = NSPoint(
            x: avatarRect.midX - textSize.width / 2,
            y: avatarRect.midY - textSize.height / 2
        )
        (avatarInitials as NSString).draw(at: textOrigin, withAttributes: initialsAttrs)
    }

    override func layout() {
        super.layout()
        let width = bounds.width

        let outerInsetX: CGFloat = 16
        let leftBase: CGFloat = isReplyRow ? (outerInsetX + 44) : (outerInsetX + 10)
        let avatarSize: CGFloat = isReplyRow ? 22 : 28
        let contentX = leftBase + avatarSize + 10
        let rightEdge = width - outerInsetX - 10
        let contentWidth = max(160, rightEdge - contentX)

        let topPad: CGFloat = isReplyRow ? 8 : 11
        let headerHeight: CGFloat = 18

        senderLabel.sizeToFit()
        let senderWidth = min(senderLabel.frame.width, contentWidth * 0.55)
        senderLabel.frame = NSRect(x: contentX, y: topPad, width: senderWidth, height: headerHeight)

        timeLabel.sizeToFit()
        timeLabel.frame = NSRect(x: contentX + senderWidth + 8, y: topPad + 1, width: timeLabel.frame.width, height: headerHeight - 1)

        var trailingX = rightEdge
        addReactionButton.frame = NSRect(x: trailingX - 24, y: topPad - 1, width: 24, height: 20)
        trailingX -= 28

        if !replyButton.isHidden {
            replyButton.sizeToFit()
            let rWidth = replyButton.frame.width + 6
            replyButton.frame = NSRect(x: trailingX - rWidth, y: topPad - 1, width: rWidth, height: 20)
        }

        // Body
        let bodyRect = (bodyLabel.stringValue as NSString).boundingRect(
            with: NSSize(width: contentWidth, height: 4000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: bodyLabel.font ?? NSFont.systemFont(ofSize: 13.5)]
        )
        let bodyHeight = ceil(bodyRect.height) + 2
        var cursorY = topPad + headerHeight + 4
        bodyLabel.frame = NSRect(x: contentX, y: cursorY, width: contentWidth, height: bodyHeight)
        cursorY += bodyHeight

        // Meeting button
        if !meetingButton.isHidden {
            meetingButton.sizeToFit()
            let mWidth = min(contentWidth, meetingButton.frame.width + 12)
            cursorY += 4
            meetingButton.frame = NSRect(x: contentX, y: cursorY, width: mWidth, height: 22)
            cursorY += 22
        }

        // Reactions row
        if !currentReactions.isEmpty {
            cursorY += 5
            reactionsContainer.frame = NSRect(x: contentX, y: cursorY, width: contentWidth, height: 22)
            var chipX: CGFloat = 0
            for button in reactionButtons where !button.isHidden {
                button.sizeToFit()
                let chipW = max(38, button.frame.width + 12)
                button.frame = NSRect(x: chipX, y: 0, width: chipW, height: 20)
                chipX += chipW + 6
            }
        } else {
            reactionsContainer.frame = .zero
        }
    }

    private func configureReactionButtons(
        reactions: [MessageReaction],
        currentUserID: UserID,
        toneColor: NSColor
    ) {
        reactionsContainer.isHidden = reactions.isEmpty
        while reactionButtons.count < reactions.count {
            let btn = NSButton(title: "", target: self, action: #selector(handleReactionChipClicked(_:)))
            btn.isBordered = false
            btn.wantsLayer = true
            btn.layer?.cornerRadius = 10
            btn.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
            reactionsContainer.addSubview(btn)
            reactionButtons.append(btn)
        }

        for (idx, button) in reactionButtons.enumerated() {
            if idx < reactions.count {
                let reaction = reactions[idx]
                let isMine = reaction.contains(userID: currentUserID)
                button.isHidden = false
                button.tag = idx
                button.title = "\(reaction.emoji) \(reaction.count)"
                button.layer?.backgroundColor = (isMine ? toneColor.withAlphaComponent(0.16) : NSColor.labelColor.withAlphaComponent(0.06)).cgColor
                button.layer?.borderColor = (isMine ? toneColor.withAlphaComponent(0.55) : NSColor.labelColor.withAlphaComponent(0.12)).cgColor
                button.layer?.borderWidth = 1
                let names = reaction.reactors.map(\.displayName).joined(separator: ", ")
                button.toolTip = "\(reaction.emoji) by \(names)"
                button.setAccessibilityLabel("\(reaction.emoji), \(reaction.count)\(isMine ? ", reacted by you" : "")")
            } else {
                button.isHidden = true
            }
        }
    }

    @objc private func handleReplyClicked() {
        if let id = currentMessageID {
            onReply?(id)
        }
    }

    @objc private func handleReactionChipClicked(_ sender: NSButton) {
        guard let id = currentMessageID, sender.tag >= 0 && sender.tag < currentReactions.count else { return }
        let emoji = currentReactions[sender.tag].emoji
        onToggleReaction?(emoji, id)
    }

    @objc private func handleAddReactionClicked() {
        guard currentMessageID != nil else { return }
        let menu = NSMenu()
        for emoji in ReactionPalette.quickEmojis {
            let item = NSMenuItem(title: emoji, action: #selector(handleReactionMenuPicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = emoji
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: addReactionButton.bounds.height), in: addReactionButton)
    }

    @objc private func handleReactionMenuPicked(_ sender: NSMenuItem) {
        guard let id = currentMessageID, let emoji = sender.representedObject as? String else { return }
        onToggleReaction?(emoji, id)
    }

    @objc private func handleMeetingClicked() {
        if let url = currentMeetingURL {
            onOpenMeeting?(url)
        }
    }
}
