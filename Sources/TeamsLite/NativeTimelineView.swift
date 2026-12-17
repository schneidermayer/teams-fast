import AppKit
import SwiftUI
import TeamsLiteCore

struct NativeTimelineView: NSViewRepresentable {
    let workspace: AccountWorkspace
    let conversation: Conversation
    let snapshot: TimelineSnapshot
    let timelineRevision: UInt64
    let canLoadPhotos: Bool
    let activeReplyRootID: MessageID?
    let highlightedMessageKey: MessageKey?
    let scrollTargetMessageKey: MessageKey?
    let scrollTargetToken: UUID
    let jumpToBottomToken: UUID
    let onReply: @MainActor (MessageID) -> Void
    let onOpenMeeting: @MainActor (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.backgroundColor = TeamsPalette.cardNS
        scroll.contentView.postsBoundsChangedNotifications = true

        let table = NSTableView()
        table.headerView = nil
        table.backgroundColor = TeamsPalette.cardNS
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none
        table.style = .plain
        table.usesAutomaticRowHeights = false
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Messages"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        scroll.documentView = table
        context.coordinator.attach(table, to: scroll)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.update(self)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        private weak var table: NSTableView?
        private var view: NativeTimelineView?
        private var rows: [TimelineRow] { view?.snapshot.rows ?? [] }
        private var layouts: [Int: MessageLayout] = [:]
        private var viewport: NSSize = .zero
        private var adjustingScroll = false
        private var lastAnchor: ScrollAnchor?

        func attach(_ table: NSTableView, to scroll: NSScrollView) {
            self.table = table
            table.delegate = self
            table.dataSource = self
            scroll.contentView.postsFrameChangedNotifications = true
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
            center.addObserver(self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: scroll.contentView)
        }

        func update(_ next: NativeTimelineView) {
            guard let table else { return }
            let previous = view
            view = next
            let switched = previous?.conversation.key != next.conversation.key
            let changed = switched || previous?.timelineRevision != next.timelineRevision
            let highlight = previous?.activeReplyRootID != next.activeReplyRootID ||
                previous?.highlightedMessageKey != next.highlightedMessageKey ||
                previous?.canLoadPhotos != next.canLoadPhotos
            let jump = previous?.jumpToBottomToken != next.jumpToBottomToken
            let search = previous?.scrollTargetToken != next.scrollTargetToken
            guard changed || highlight || jump || search else { return }

            adjustingScroll = true
            defer { adjustingScroll = false }
            let oldTop = table.rows(in: table.visibleRect).location
            let pinned = table.frame.height - table.visibleRect.maxY <= 44
            let offset = oldTop < table.numberOfRows ? table.visibleRect.minY - table.rect(ofRow: oldTop).minY : 0
            if switched { lastAnchor = next.workspace.scrollAnchorsByChat[next.conversation.chatID] }
            if changed {
                layouts.removeAll(keepingCapacity: true)
                table.reloadData()
            } else if highlight {
                let range = table.rows(in: table.visibleRect)
                if range.length > 0 {
                    table.reloadData(forRowIndexes: IndexSet(integersIn: range.location..<NSMaxRange(range)), columnIndexes: [0])
                }
            }

            guard !rows.isEmpty else { return }
            let index = next.snapshot.rowIndexByMessageID
            if let key = next.scrollTargetMessageKey, key.conversationKey == next.conversation.key,
               let row = index[key.messageID], search || previous?.snapshot.rowIndexByMessageID[key.messageID] == nil {
                lastAnchor = ScrollAnchor(messageID: key.messageID, isPinnedToBottom: false)
                scroll(to: table.rect(ofRow: row).midY - table.visibleRect.height / 2)
            } else if switched, let anchor = lastAnchor,
                      !anchor.isPinnedToBottom, let id = anchor.messageID, let row = index[id] {
                scroll(to: table.rect(ofRow: row).minY)
            } else if switched || jump || (changed && pinned) {
                lastAnchor = nil
                table.scrollRowToVisible(rows.count - 1)
            } else if changed, let oldRows = previous?.snapshot.rows,
                      oldRows.indices.contains(oldTop), let row = index[oldRows[oldTop].message.messageID] {
                // Preserve the visible message when loading history or expanding a thread.
                scroll(to: table.rect(ofRow: row).minY + offset)
            }
        }

        private func scroll(to y: CGFloat) {
            guard let table else { return }
            table.scroll(NSPoint(x: 0, y: max(0, min(y, table.frame.height - table.visibleRect.height))))
        }

        @objc private func scrolled() {
            guard !adjustingScroll, let table, let view else { return }
            let rect = table.visibleRect
            let first = table.rows(in: rect).location
            guard rows.indices.contains(first) else { return }
            let distance = max(0, table.frame.height - rect.maxY)
            let pinned = distance <= 44
            let id = rows[first].message.messageID
            guard lastAnchor?.messageID != id || lastAnchor?.isPinnedToBottom != pinned else { return }
            let anchor = ScrollAnchor(messageID: id, offsetFromBottom: pinned ? 0 : distance, isPinnedToBottom: pinned)
            lastAnchor = anchor
            Task { @MainActor in
                guard !view.workspace.isSignedOut else { return }
                view.workspace.updateScrollAnchor(anchor, for: view.conversation.chatID)
            }
        }

        @objc private func resized() {
            guard let table, let size = table.enclosingScrollView?.contentSize, size.width > 0,
                  size != viewport else { return }
            let wasAdjusting = adjustingScroll
            adjustingScroll = true
            defer { adjustingScroll = wasAdjusting }
            let reflow = viewport.width != size.width
            viewport = size
            if reflow {
                layouts.removeAll(keepingCapacity: true)
                table.reloadData()
            }
            if lastAnchor?.isPinnedToBottom != false && !rows.isEmpty {
                table.scrollRowToVisible(rows.count - 1)
            } else if reflow, let id = lastAnchor?.messageID, let row = view?.snapshot.rowIndexByMessageID[id] {
                scroll(to: table.rect(ofRow: row).minY)
            }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        private func layout(for row: Int) -> MessageLayout {
            if let layout = layouts[row] { return layout }
            let layout = MessageLayout(
                rows[row], previous: row > 0 ? rows[row - 1].message : nil,
                width: max(300, viewport.width), channel: view?.conversation.kind == .channel
            )
            layouts[row] = layout
            return layout
        }

        func tableView(_ table: NSTableView, heightOfRow row: Int) -> CGFloat {
            rows.indices.contains(row) ? layout(for: row).height : 0
        }

        func tableView(_ table: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let view, rows.indices.contains(row) else { return nil }
            let cell = table.makeView(withIdentifier: MessageCell.reuseID, owner: self) as? MessageCell ?? MessageCell()
            cell.configure(rows[row], layout: layout(for: row), view: view)
            return cell
        }
    }
}

// Measure once for both the table's row height and the visible cell.
@MainActor
private struct MessageLayout {
    static let font = NSFont.systemFont(ofSize: 14)
    static let chipWidth: CGFloat = 56
    let outgoing: Bool
    let bubble: NSRect
    let avatar: NSRect
    let header: NSRect
    let body: NSRect
    let reactionColumns: Int
    let height: CGFloat

    init(_ row: TimelineRow, previous: ChatMessage?, width: CGFloat, channel: Bool) {
        let message = row.message
        outgoing = !channel && message.isFromCurrentUser
        let sameSender = previous?.senderID == message.senderID && previous?.senderName == message.senderName &&
            previous?.isFromCurrentUser == message.isFromCurrentUser
        let elapsed = message.timestamp.timeIntervalSince(previous?.timestamp ?? .distantPast)
        let compact = !channel && sameSender && (0..<300).contains(elapsed) &&
            Calendar.current.isDate(previous?.timestamp ?? .distantPast, inSameDayAs: message.timestamp)
        let lane = min(920, width - 48)
        let left = floor((width - lane) / 2) + (row.isReply ? 36 : 0)
        let right = floor((width + lane) / 2)
        let contentLeft = left + 40
        let maximum = channel ? right - contentLeft - 12 : floor(lane * 0.78)
        let text = (message.body as NSString).boundingRect(
            with: NSSize(width: maximum - 28, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: Self.font]
        )
        let bubbleWidth = min(maximum, max(row.meetingURL == nil ? 36 : 146, ceil(text.width) + 28))
        let x = outgoing ? right - bubbleWidth : contentLeft
        let y: CGFloat = compact ? 2 : 30
        let bubbleHeight = ceil(text.height) + 16 + (row.meetingURL == nil ? 0 : 28)
        bubble = NSRect(x: x, y: y, width: bubbleWidth, height: bubbleHeight)
        body = NSRect(x: x + 12, y: y + 7, width: bubbleWidth - 24, height: ceil(text.height) + 2)
        avatar = compact || outgoing ? .zero : NSRect(x: left, y: 12, width: 32, height: 32)
        header = compact ? .zero : NSRect(x: contentLeft, y: 8, width: right - contentLeft, height: 18)
        reactionColumns = max(1, Int((right - contentLeft) / Self.chipWidth))
        let lines = (message.reactions.count + reactionColumns - 1) / reactionColumns
        height = bubble.maxY + CGFloat(lines * 26) + 2
    }
}

@MainActor
private final class MessageCell: NSTableCellView {
    static let reuseID = NSUserInterfaceItemIdentifier("Message")
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private let header = NSTextField(labelWithString: "")
    private let body = NSTextField(wrappingLabelWithString: "")
    private let add = NSButton()
    private let reply = NSButton()
    private let meeting = NSButton()
    private var chips: [NSButton] = []
    private var row: TimelineRow?
    private var timeline: NativeTimelineView?
    private var layoutInfo: MessageLayout?
    private var photo: NSImage?
    private var photoTask: Task<Void, Never>?

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = Self.reuseID
        header.lineBreakMode = .byTruncatingTail
        header.font = .systemFont(ofSize: 12)
        header.textColor = .secondaryLabelColor
        body.font = MessageLayout.font
        body.isSelectable = true
        body.allowsEditingTextAttributes = true
        body.maximumNumberOfLines = 0
        body.lineBreakMode = .byWordWrapping
        addSubview(header)
        addSubview(body)
        for button in [add, reply, meeting] {
            button.isBordered = false
            button.font = .systemFont(ofSize: 12, weight: .medium)
            button.target = self
            addSubview(button)
        }
        add.image = NSImage(systemSymbolName: "face.smiling", accessibilityDescription: "Add reaction")
        add.imagePosition = .imageOnly
        add.contentTintColor = .secondaryLabelColor
        add.toolTip = "Add reaction"
        add.action = #selector(addReaction)
        reply.contentTintColor = TeamsPalette.brandNS
        reply.action = #selector(replyInThread)
        meeting.title = "Join meeting"
        meeting.image = NSImage(systemSymbolName: "video", accessibilityDescription: nil)
        meeting.imagePosition = .imageLeading
        meeting.contentTintColor = TeamsPalette.brandNS
        meeting.action = #selector(joinMeeting)
    }

    required init?(coder: NSCoder) { nil }

    override func prepareForReuse() {
        super.prepareForReuse()
        photoTask?.cancel()
        timeline = nil
        row = nil
        photo = nil
    }

    func configure(_ row: TimelineRow, layout: MessageLayout, view: NativeTimelineView) {
        self.row = row
        timeline = view
        layoutInfo = layout
        let message = row.message
        let writable = view.workspace.canSend(in: view.conversation.chatID)
        let timestamp = message.timestamp.formatted(
            date: Calendar.current.isDateInToday(message.timestamp) ? .omitted : .abbreviated, time: .shortened
        )
        header.stringValue = layout.outgoing ? timestamp : "\(message.senderName)   \(timestamp)"
        header.alignment = layout.outgoing ? .right : .left
        header.frame = layout.header
        body.attributedStringValue = formattedBody(message, currentUser: view.workspace.profile.userID)
        body.toolTip = timestamp
        body.frame = layout.body
        if writable, case .rootMessage(_, let count, _) = row, view.conversation.kind == .channel {
            reply.title = count > 0 ? "Reply (\(count))" : "Reply in thread"
            reply.frame = NSRect(x: layout.header.maxX - 110, y: layout.header.minY, width: 110, height: 18)
            header.frame.size.width -= 112
            reply.isHidden = false
        } else {
            reply.isHidden = true
        }
        let bubble = layout.bubble
        add.isHidden = !writable
        add.frame = NSRect(x: layout.outgoing ? bubble.minX - 28 : bubble.maxX + 2,
                           y: bubble.minY + 4, width: 26, height: 24)
        meeting.isHidden = row.meetingURL == nil
        meeting.frame = NSRect(x: bubble.minX + 12, y: bubble.maxY - 30, width: 112, height: 24)
        configureChips(message.reactions, layout: layout, currentUser: view.workspace.profile.userID)
        photoTask?.cancel()
        photo = nil
        needsDisplay = true
        let sender = message.senderID ?? (message.isFromCurrentUser ? view.workspace.profile.userID : view.conversation.peerID)
        if view.canLoadPhotos, !layout.avatar.isEmpty, let id = sender {
            photoTask = Task { [weak self, workspace = view.workspace] in
                guard let data = await workspace.profilePhoto(for: id), !Task.isCancelled,
                      let self, self.row?.id == row.id else { return }
                self.photo = NSImage(data: data)
                self.needsDisplay = true
            }
        }
    }

    private func formattedBody(_ message: ChatMessage, currentUser: UserID) -> NSAttributedString {
        let string = message.body
        let text = NSMutableAttributedString(string: string, attributes: [
            .font: MessageLayout.font, .foregroundColor: NSColor.labelColor
        ])
        for mention in message.mentions ?? [] {
            let range = (string as NSString).range(of: mention.text)
            guard range.location != NSNotFound else { continue }
            text.addAttribute(.foregroundColor, value: TeamsPalette.brandNS, range: range)
            if mention.userID == currentUser {
                text.addAttribute(.backgroundColor, value: NSColor.systemOrange.withAlphaComponent(0.2), range: range)
            }
        }
        if string.localizedCaseInsensitiveContains("http") {
            Self.detector?.enumerateMatches(in: string, range: NSRange(location: 0, length: text.length)) { match, _, _ in
                guard let match, let url = match.url, url.scheme == "https" || url.scheme == "http",
                      !MeetingHandoff.isPermittedMeetingURL(url) else { return }
                text.addAttribute(.link, value: url, range: match.range)
            }
        }
        return text
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let layout = layoutInfo, let row, let timeline else { return }
        let highlighted = timeline.highlightedMessageKey == row.id
        let replying = timeline.activeReplyRootID == row.message.messageID
        let fill = highlighted ? NSColor.systemYellow.withAlphaComponent(0.22) :
            (layout.outgoing || replying ? TeamsPalette.brandTintNS : TeamsPalette.canvasNS)
        fill.setFill()
        NSBezierPath(roundedRect: layout.bubble, xRadius: 6, yRadius: 6).fill()
        if row.message.mentions?.contains(where: { $0.userID == timeline.workspace.profile.userID }) == true {
            NSColor.systemOrange.setFill()
            NSRect(x: layout.bubble.minX, y: layout.bubble.minY + 4, width: 3, height: layout.bubble.height - 8).fill()
        }
        if row.isReply {
            TeamsPalette.brandNS.withAlphaComponent(0.45).setFill()
            NSRect(x: layout.bubble.minX - 54, y: 0, width: 2, height: bounds.height).fill()
        }

        let avatar = layout.avatar
        guard !avatar.isEmpty else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(ovalIn: avatar).addClip()
        if let photo {
            photo.draw(in: avatar, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        } else {
            TeamsPalette.brandTintNS.setFill()
            avatar.fill()
            let name = initials(for: row.message.senderName) as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: TeamsPalette.brandNS
            ]
            let size = name.size(withAttributes: attributes)
            name.draw(at: NSPoint(x: avatar.midX - size.width / 2, y: avatar.midY - size.height / 2), withAttributes: attributes)
        }
    }

    private func configureChips(_ reactions: [MessageReaction], layout: MessageLayout, currentUser: UserID) {
        while chips.count < reactions.count {
            let button = NSButton(title: "", target: self, action: #selector(toggleChip))
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = 11
            button.font = .systemFont(ofSize: 12)
            addSubview(button)
            chips.append(button)
        }
        for (i, chip) in chips.enumerated() {
            chip.isHidden = i >= reactions.count
            guard !chip.isHidden else { continue }
            let reaction = reactions[i]
            let mine = reaction.contains(userID: currentUser)
            chip.tag = i
            chip.isEnabled = !add.isHidden
            chip.title = "\(reaction.emoji) \(reaction.count)"
            chip.toolTip = reaction.reactors.map(\.displayName).joined(separator: ", ")
            chip.setAccessibilityLabel(chip.title + (mine ? ", reacted by you" : ""))
            chip.layer?.backgroundColor = (mine ? TeamsPalette.brandTintNS : TeamsPalette.canvasNS).cgColor
            chip.layer?.borderColor = (mine ? TeamsPalette.brandNS : TeamsPalette.cardBorderNS).cgColor
            chip.layer?.borderWidth = 1
            let width = MessageLayout.chipWidth
            let column = CGFloat(i % layout.reactionColumns)
            let line = CGFloat(i / layout.reactionColumns)
            let x = layout.outgoing ? layout.bubble.maxX - (column + 1) * width : layout.bubble.minX + column * width
            chip.frame = NSRect(x: x, y: layout.bubble.maxY + 3 + line * 26, width: width - 4, height: 22)
        }
    }

    @objc private func replyInThread() {
        if let row { timeline?.onReply(row.message.messageID) }
    }

    @objc private func joinMeeting() {
        if let url = row?.meetingURL { timeline?.onOpenMeeting(url) }
    }

    @objc private func toggleChip(_ sender: NSButton) {
        guard let message = row?.message, message.reactions.indices.contains(sender.tag) else { return }
        timeline?.workspace.toggleReaction(emoji: message.reactions[sender.tag].emoji, on: message.messageID, in: message.key.chatID)
    }

    @objc private func addReaction() {
        guard let message = row?.message, let workspace = timeline?.workspace else { return }
        let menu = NSMenu()
        for emoji in ReactionPalette.quickEmojis {
            let item = menu.addItem(withTitle: emoji, action: #selector(pickReaction), keyEquivalent: "")
            item.target = self
            item.representedObject = message.key
            if message.reactions.contains(where: { $0.emoji == emoji && $0.contains(userID: workspace.profile.userID) }) {
                item.state = .on
            }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: add.bounds.height), in: add)
    }

    @objc private func pickReaction(_ sender: NSMenuItem) {
        guard let message = row?.message, sender.representedObject as? MessageKey == message.key else { return }
        timeline?.workspace.toggleReaction(emoji: sender.title, on: message.messageID, in: message.key.chatID)
    }
}
