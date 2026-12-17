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
        let scroll = TimelineScrollView()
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
        fileprivate private(set) var view: NativeTimelineView?
        private var rows: [TimelineRow] { view?.snapshot.rows ?? [] }
        private var layouts: [Int: MessageLayout] = [:]
        private var measurements = TextMeasurements()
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
            if previous?.workspace !== next.workspace {
                measurements = TextMeasurements.forWorkspace(next.workspace)
            }
            let switched = previous?.conversation.key != next.conversation.key || previous?.workspace !== next.workspace
            let changed = switched || previous?.timelineRevision != next.timelineRevision
            let highlight = previous?.activeReplyRootID != next.activeReplyRootID ||
                previous?.highlightedMessageKey != next.highlightedMessageKey ||
                previous?.canLoadPhotos != next.canLoadPhotos
            let jump = previous?.jumpToBottomToken != next.jumpToBottomToken
            let search = previous?.scrollTargetToken != next.scrollTargetToken
            guard changed || highlight || jump || search else { return }

            (table.enclosingScrollView as? TimelineScrollView)?.dismissActions()
            adjustingScroll = true
            defer { adjustingScroll = false }
            let oldTop = table.rows(in: table.visibleRect).location
            let pinned = table.frame.height - table.visibleRect.maxY <= 44
            let offset = oldTop < table.numberOfRows ? table.visibleRect.minY - table.rect(ofRow: oldTop).minY : 0
            if switched { lastAnchor = next.workspace.scrollAnchorsByChat[next.conversation.chatID] }
            if changed, !switched, !highlight, let oldRows = previous?.snapshot.rows,
               oldRows.count == rows.count {
                var updates = IndexSet()
                for index in rows.indices where rows[index] != oldRows[index] {
                    updates.insert(index)
                    // Adjacent sender and date determine grouping.
                    if index + 1 < rows.count { updates.insert(index + 1) }
                }
                if !updates.isEmpty {
                    for index in updates { layouts[index] = nil }
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0
                        table.noteHeightOfRows(withIndexesChanged: updates)
                        table.reloadData(forRowIndexes: updates, columnIndexes: [0])
                    }
                }
            } else if changed {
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
                scroll(to: table.rect(ofRow: row).minY + offset)
            }
        }

        private func scroll(to y: CGFloat) {
            guard let table else { return }
            table.scroll(NSPoint(x: 0, y: max(0, min(y, table.frame.height - table.visibleRect.height))))
        }

        @objc private func scrolled() {
            guard !adjustingScroll, let table, let view else { return }
            (table.enclosingScrollView as? TimelineScrollView)?.dismissActions()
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
            (table.enclosingScrollView as? TimelineScrollView)?.dismissActions()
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
                width: max(300, viewport.width), channel: view?.conversation.kind == .channel,
                measurements: measurements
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
            cell.coordinator = self
            cell.configure(rows[row], layout: layout(for: row), view: view)
            return cell
        }
    }
}

// A single overlay above the clip view can cross row boundaries, including compact messages.
@MainActor
final class TimelineScrollView: NSScrollView {
    private weak var activeCell: MessageCell?
    private var actions: ReactionBar?

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .inVisibleRect, .activeInKeyWindow],
            owner: self
        ))
    }

    required init?(coder: NSCoder) { nil }

    override func mouseEntered(with event: NSEvent) {
        updateHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        if actions?.isPicking != true { dismissActions() }
    }

    func updateHover(at point: NSPoint) {
        if let actions {
            if actions.frame.insetBy(dx: -3, dy: -3).contains(point) || actions.isPicking {
                actions.highlight(at: actions.convert(point, from: self))
                return
            }
            actions.highlight(at: nil)
            // A short bubble can be narrower than the pointer's path to the farthest emoji.
            if let activeCell, let bubble = activeCell.bubble, bubble.width < actions.frame.width {
                let anchor = convert(bubble, from: activeCell)
                if anchor.union(actions.frame).contains(point) { return }
            }
        }
        guard let table = documentView as? NSTableView else { return }
        let row = table.row(at: table.convert(point, from: self))
        guard row >= 0, let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? MessageCell,
              let bubble = cell.bubble, bubble.insetBy(dx: -5, dy: -3).contains(cell.convert(point, from: self)) else {
            dismissActions()
            return
        }
        guard activeCell !== cell else { return }
        dismissActions()
        guard let bar = cell.makeActions() else { return }
        let anchor = table.convert(bubble, from: cell)
        let viewport = table.visibleRect
        var rect = bar.bounds
        let leading = cell.outgoing ? viewport.minX + 8 : anchor.minX
        rect.origin.x = min(viewport.maxX - rect.width - 8, max(leading, anchor.maxX - rect.width))
        rect.origin.y = anchor.minY - rect.height + 5
        if rect.minY < viewport.minY + 2 {
            rect.origin.y = min(anchor.maxY - 5, viewport.maxY - rect.height - 2)
        }
        bar.frame = convert(rect, from: table)
        addSubview(bar, positioned: .above, relativeTo: contentView)
        activeCell = cell
        actions = bar
    }

    func dismissActions() {
        actions?.dismissPicker()
        actions?.removeFromSuperview()
        actions = nil
        activeCell = nil
    }
}

@MainActor
private final class TextMeasurements {
    private static let caches = NSMapTable<AccountWorkspace, TextMeasurements>(
        keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory
    )
    private var entries: [MessageKey: (body: String, width: CGFloat, size: NSSize)] = [:]

    static func forWorkspace(_ workspace: AccountWorkspace) -> TextMeasurements {
        if let cache = caches.object(forKey: workspace) { return cache }
        let cache = TextMeasurements()
        caches.setObject(cache, forKey: workspace)
        return cache
    }

    func size(of message: ChatMessage, width: CGFloat) -> NSSize {
        if let entry = entries[message.key], entry.width == width, entry.body == message.body {
            return entry.size
        }
        let size = (message.body as NSString).boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: MessageLayout.font]
        ).size
        if entries.count >= 4096 { entries.removeAll(keepingCapacity: true) }
        entries[message.key] = (message.body, width, size)
        return size
    }
}

@MainActor
private struct MessageLayout {
    static let font = NSFont.systemFont(ofSize: 14)
    let outgoing: Bool
    let startsDay: Bool
    let bubble: NSRect
    let avatar: NSRect
    let header: NSRect
    let body: NSRect
    let chipFrames: [NSRect]
    let height: CGFloat

    init(_ row: TimelineRow, previous: ChatMessage?, width: CGFloat, channel: Bool, measurements: TextMeasurements) {
        let message = row.message
        outgoing = !channel && message.isFromCurrentUser
        let sameSender = previous?.senderID == message.senderID && previous?.senderName == message.senderName &&
            previous?.isFromCurrentUser == message.isFromCurrentUser
        let elapsed = message.timestamp.timeIntervalSince(previous?.timestamp ?? .distantPast)
        startsDay = previous.map { !Calendar.current.isDate($0.timestamp, inSameDayAs: message.timestamp) } ?? true
        let dayInset: CGFloat = startsDay ? 30 : 0
        let compact = !channel && sameSender && (0..<300).contains(elapsed) && !startsDay
        let lane = min(920, width - 48)
        let left = floor((width - lane) / 2) + (row.isReply ? 36 : 0)
        let right = floor((width + lane) / 2)
        let contentLeft = left + 40
        let maximum = min(right - contentLeft - 24, channel ? lane : floor(lane * 0.78))
        let text = measurements.size(of: message, width: maximum - 28)
        let bubbleWidth = min(maximum, max(row.meetingURL == nil ? 36 : 146, ceil(text.width) + 28))
        let x = outgoing ? right - bubbleWidth : contentLeft
        let y: CGFloat = compact ? 2 : 30 + dayInset
        let bubbleHeight = ceil(text.height) + 16 + (row.meetingURL == nil ? 0 : 28)
        bubble = NSRect(x: x, y: y, width: bubbleWidth, height: bubbleHeight)
        body = NSRect(x: x + 12, y: y + 7, width: bubbleWidth - 24, height: ceil(text.height) + 2)
        avatar = compact || outgoing ? .zero : NSRect(x: left, y: 12 + dayInset, width: 32, height: 32)
        header = compact ? .zero : NSRect(x: contentLeft, y: 8 + dayInset, width: right - contentLeft, height: 18)
        var frames: [NSRect] = []
        var used: CGFloat = 0
        var top = bubble.maxY - 2
        for reaction in message.reactions {
            let width: CGFloat = switch reaction.count {
            case 1: 32
            case 2...9: 44
            case 10...99: 52
            default: 62
            }
            if used + width > right - contentLeft {
                used = 0
                top += 28
            }
            let origin = outgoing ? right - used - width : contentLeft + used
            frames.append(NSRect(x: origin, y: top, width: width, height: 24))
            used += width + 4
        }
        chipFrames = frames
        height = (frames.last?.maxY ?? bubble.maxY) + 4
    }
}

@MainActor
private final class MessageCell: NSTableCellView {
    static let reuseID = NSUserInterfaceItemIdentifier("Message")
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private let header = NSTextField(labelWithString: "")
    private let body = NSTextField(wrappingLabelWithString: "")
    private let reply = NSButton()
    private let meeting = NSButton()
    private var chips: [NSButton] = []
    var bubble: NSRect? { layoutInfo?.bubble }
    var outgoing: Bool { layoutInfo?.outgoing == true }
    private var row: TimelineRow?
    weak var coordinator: NativeTimelineView.Coordinator?
    private var timeline: NativeTimelineView? { coordinator?.view }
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
        for button in [reply, meeting] {
            button.isBordered = false
            button.font = .systemFont(ofSize: 12, weight: .medium)
            button.target = self
            addSubview(button)
        }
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
        coordinator = nil
        row = nil
        photo = nil
    }

    func configure(_ row: TimelineRow, layout: MessageLayout, view: NativeTimelineView) {
        self.row = row
        layoutInfo = layout
        let message = row.message
        let writable = view.workspace.canSend(in: view.conversation.chatID)
        let timestamp = message.timestamp.formatted(date: .omitted, time: .shortened)
        let label = NSMutableAttributedString()
        if !layout.outgoing {
            label.append(NSAttributedString(string: message.senderName + "   ", attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.labelColor
            ]))
        }
        label.append(NSAttributedString(string: timestamp, attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor
        ]))
        let style = NSMutableParagraphStyle()
        style.alignment = layout.outgoing ? .right : .left
        style.lineBreakMode = .byTruncatingTail
        label.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: label.length))
        header.attributedStringValue = label
        header.frame = layout.header
        body.attributedStringValue = formattedBody(message, currentUser: view.workspace.profile.userID)
        body.toolTip = message.timestamp.formatted(date: .abbreviated, time: .shortened)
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
        meeting.isHidden = row.meetingURL == nil
        meeting.frame = NSRect(x: bubble.minX + 12, y: bubble.maxY - 30, width: 112, height: 24)
        configureChips(message.reactions, layout: layout, currentUser: view.workspace.profile.userID, writable: writable)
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
        if layout.startsDay {
            let date = row.message.timestamp.formatted(date: .complete, time: .omitted) as NSString
            let style: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.secondaryLabelColor
            ]
            let width = date.size(withAttributes: style).width
            let x = floor((bounds.width - width) / 2)
            date.draw(at: NSPoint(x: x, y: 12), withAttributes: style)
            TeamsPalette.cardBorderNS.setFill()
            for start in [24, x + width + 12] {
                NSRect(x: start, y: 19, width: max(0, x - 36), height: 1).fill()
            }
        }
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
            let tint = row.message.isFromCurrentUser
                ? timeline.workspace.profile.badgeTone.nsColor : TeamsPalette.avatarTint(row.message.senderName)
            tint.withAlphaComponent(0.16).setFill()
            avatar.fill()
            let name = initials(for: row.message.senderName) as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: tint
            ]
            let size = name.size(withAttributes: attributes)
            name.draw(at: NSPoint(x: avatar.midX - size.width / 2, y: avatar.midY - size.height / 2), withAttributes: attributes)
        }
    }

    private func configureChips(_ reactions: [MessageReaction], layout: MessageLayout, currentUser: UserID, writable: Bool) {
        while chips.count < reactions.count {
            let button = NSButton(title: "", target: self, action: #selector(toggleChip))
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = 12
            button.font = .systemFont(ofSize: 13, weight: .medium)
            addSubview(button)
            chips.append(button)
        }
        for (i, chip) in chips.enumerated() {
            chip.isHidden = i >= reactions.count
            guard !chip.isHidden else { continue }
            let reaction = reactions[i]
            let mine = reaction.contains(userID: currentUser)
            chip.tag = i
            chip.isEnabled = writable
            let count = reaction.count > 99 ? "99+" : String(reaction.count)
            chip.title = reaction.count == 1 ? reaction.emoji : "\(reaction.emoji) \(count)"
            let names = reaction.reactors.map { $0.userID == currentUser ? "You" : $0.displayName }.joined(separator: ", ")
            chip.toolTip = names
            chip.setAccessibilityLabel("\(reaction.emoji), \(reaction.count), \(names)")
            chip.contentTintColor = mine ? TeamsPalette.brandNS : .labelColor
            chip.layer?.backgroundColor = (mine ? TeamsPalette.brandTintNS : TeamsPalette.cardNS).cgColor
            chip.layer?.borderColor = (mine ? TeamsPalette.brandNS : NSColor.separatorColor).cgColor
            chip.layer?.borderWidth = 1
            chip.frame = layout.chipFrames[i]
        }
    }

    @objc private func replyInThread() {
        if let row { timeline?.onReply(row.message.messageID) }
    }

    @objc private func joinMeeting() {
        if let url = row?.meetingURL { timeline?.onOpenMeeting(url) }
    }

    @objc private func toggleChip(_ sender: NSButton) {
        guard let timeline, let message = row?.message, message.key.conversationKey == timeline.conversation.key,
              message.reactions.indices.contains(sender.tag) else { return }
        timeline.workspace.toggleReaction(emoji: message.reactions[sender.tag].emoji, on: message.messageID, in: message.key.chatID)
    }

    func makeActions() -> ReactionBar? {
        guard let message = row?.message, message.key.conversationKey == timeline?.conversation.key,
              let workspace = timeline?.workspace, workspace.canSend(in: message.key.chatID) else { return nil }
        let selected = message.reactions.filter { $0.contains(userID: workspace.profile.userID) }.map(\.emoji)
        let key = message.key
        return ReactionBar(selected: Set(selected), canReply: !reply.isHidden) { [weak self, weak workspace] action in
            guard let self, let workspace, !workspace.isSignedOut, self.timeline?.workspace === workspace,
                  self.row?.id == key, self.timeline?.conversation.key == key.conversationKey else { return }
            (self.enclosingScrollView as? TimelineScrollView)?.dismissActions()
            switch action {
            case .react(let emoji):
                workspace.toggleReaction(emoji: emoji, on: key.messageID, in: key.chatID)
            case .reply:
                self.replyInThread()
            case .copy:
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(message.body, forType: .string)
            }
        }
    }
}
