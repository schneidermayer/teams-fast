import AppKit
import SwiftUI

private let reactions = [
    ("👍", "Like"), ("❤️", "Heart"), ("😂", "Laugh"), ("😮", "Surprised"),
    ("😢", "Sad"), ("😠", "Angry"), ("👏", "Applause"), ("🎉", "Celebrate"),
    ("👀", "Eyes"), ("🚀", "Rocket"), ("🙏", "Thanks"), ("👎", "Dislike"),
    ("🙌", "Hooray"), ("🤞", "Fingers crossed"), ("👋", "Wave"), ("🤝", "Handshake"),
    ("✋", "Raised hand"), ("🍀", "Good luck"), ("🙂", "Smile"), ("😁", "Grin"),
    ("😉", "Wink"), ("🤔", "Thinking"), ("😊", "Blush"), ("🤗", "Hug"),
    ("🤦", "Facepalm"), ("😎", "Cool"), ("🤒", "Sick"), ("😭", "Cry"),
    ("💯", "Hundred"), ("🔥", "Fire"), ("✅", "Check"), ("💡", "Idea"),
    ("⭐️", "Star"), ("💪", "Strong"), ("👌", "OK"), ("🫶", "Heart hands"),
    ("🤩", "Star struck"), ("😅", "Relieved"), ("🫡", "Salute"), ("🤯", "Mind blown"),
    ("☕️", "Coffee"), ("🎂", "Birthday"), ("🏆", "Trophy"), ("💜", "Purple heart")
]

struct ReactionPicker: View {
    let selected: Set<String>
    let toggle: (String) -> Void
    @State private var hovered: String?
    @State private var query = ""

    var body: some View {
        VStack(spacing: 8) {
            TextField("Search reactions", text: $query)
                .textFieldStyle(.roundedBorder)
            let matches = reactions.filter {
                query.isEmpty || $0.1.localizedStandardContains(query) || $0.0 == query
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 0), count: 8), spacing: 0) {
                ForEach(matches, id: \.0) { emoji, name in
                    let mine = selected.contains(emoji)
                    let label = mine ? "Remove \(name)" : name
                    Button { toggle(emoji) } label: {
                        Text(emoji).font(.system(size: 21))
                            .frame(width: 34, height: 34)
                            .background(mine ? TeamsPalette.brandTint : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .background(hovered == emoji ? Color.primary.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .onHover { hovered = $0 ? emoji : nil }
                    .accessibilityLabel(label)
                    .help(label)
                }
            }
            .frame(width: 272, height: 204, alignment: .top)
            .overlay {
                if matches.isEmpty { Text("No matching emoji").foregroundStyle(.secondary) }
            }
        }
        .padding(12)
    }
}

@MainActor
final class ReactionBar: NSView, NSPopoverDelegate {
    enum Action {
        case react(String), reply, copy
    }

    private let selected: Set<String>
    private let perform: (Action) -> Void
    private var popover: NSPopover?
    private var buttons: [NSButton] = []
    private var nextX: CGFloat = 4
    private weak var hovered: NSButton?
    var isPicking: Bool { popover?.isShown == true }

    init(selected: Set<String>, canReply: Bool, perform: @escaping (Action) -> Void) {
        self.selected = selected
        self.perform = perform
        super.init(frame: NSRect(x: 0, y: 0, width: 0, height: 36))
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 7
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        shadow.shadowColor = .black.withAlphaComponent(0.19)
        self.shadow = shadow

        for (emoji, name) in reactions.prefix(5) {
            let mine = selected.contains(emoji)
            let button = action(mine ? "Remove \(name)" : name, #selector(react))
            button.title = emoji
            button.font = .systemFont(ofSize: 18)
            button.setAccessibilityValue(mine)
        }
        let more = action("More reactions", #selector(showPicker))
        more.image = Self.moreIcon
        more.contentTintColor = TeamsPalette.brandNS
        let separator = NSBox(frame: NSRect(x: more.frame.maxX + 8, y: 9, width: 1, height: 18))
        separator.boxType = .separator
        addSubview(separator)
        nextX = separator.frame.maxX + 4
        if canReply {
            let reply = action("Reply in thread", #selector(reply))
            reply.image = NSImage(systemSymbolName: "arrowshape.turn.up.left", accessibilityDescription: nil)
            reply.contentTintColor = .secondaryLabelColor
        }
        let copy = action("Copy message", #selector(copyText))
        copy.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        copy.contentTintColor = .secondaryLabelColor
        frame.size.width = copy.frame.maxX + 5
        updateColors()
    }

    required init?(coder: NSCoder) { nil }

    private func action(_ label: String, _ selector: Selector) -> NSButton {
        let button = NSButton(title: "", target: self, action: selector)
        button.isBordered = false
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.frame = NSRect(x: nextX, y: 3, width: 30, height: 30)
        nextX += 32
        button.wantsLayer = true
        button.layer?.cornerRadius = 6
        addSubview(button)
        buttons.append(button)
        return button
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private static let moreIcon: NSImage = {
        let icon = NSImage(size: NSSize(width: 22, height: 22), flipped: false) { _ in
            NSImage(systemSymbolName: "face.smiling", accessibilityDescription: nil)?
                .draw(in: NSRect(x: 0, y: 4, width: 18, height: 18))
            NSImage(systemSymbolName: "plus.circle.fill", accessibilityDescription: nil)?
                .draw(in: NSRect(x: 11, y: 0, width: 11, height: 11))
            return true
        }
        icon.isTemplate = true
        return icon
    }()

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = TeamsPalette.cardNS.cgColor
            layer?.borderColor = TeamsPalette.cardBorderNS.cgColor
            for button in buttons {
                let mine = selected.contains(button.title)
                let color: NSColor = hovered === button ? .labelColor.withAlphaComponent(0.09) : mine ? TeamsPalette.brandTintNS : .clear
                button.layer?.backgroundColor = color.cgColor
            }
        }
    }

    func highlight(at point: NSPoint?) {
        let button = point.flatMap { p in buttons.first { $0.frame.contains(p) } }
        if button !== hovered {
            hovered = button
            updateColors()
        }
    }

    @objc private func react(_ sender: NSButton) { perform(.react(sender.title)) }
    @objc private func reply() { perform(.reply) }
    @objc private func copyText() { perform(.copy) }

    @objc private func showPicker(_ sender: NSButton) {
        if isPicking { dismissPicker(); return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.delegate = self
        popover.animates = false
        let picker = ReactionPicker(selected: selected) { [weak self] emoji in
            self?.perform(.react(emoji))
        }
        let host = NSHostingController(rootView: picker)
        popover.contentViewController = host
        popover.contentSize = host.view.fittingSize
        self.popover = popover
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }

    func dismissPicker() {
        popover?.delegate = nil
        popover?.close()
        popover = nil
    }

    func popoverDidClose(_ notification: Notification) {
        popover = nil
        (superview as? TimelineScrollView)?.dismissActions()
    }
}
