import SwiftUI

struct ReactionPicker: View {
    private static let items = [
        ("👍", "Like"), ("❤️", "Heart"), ("😂", "Laugh"), ("😮", "Surprised"),
        ("😢", "Sad"), ("😠", "Angry"), ("👏", "Applause"), ("🎉", "Celebrate"),
        ("👀", "Eyes"), ("🚀", "Rocket"), ("🙏", "Thanks"), ("👎", "Dislike"),
        ("🙌", "Hooray"), ("🤞", "Fingers crossed"), ("👋", "Wave"), ("🤝", "Handshake"),
        ("✋", "Raised hand"), ("🍀", "Good luck"), ("🙂", "Smile"), ("😁", "Grin"),
        ("😉", "Wink"), ("🤔", "Thinking"), ("😊", "Blush"), ("🤗", "Hug"),
        ("🤦", "Facepalm"), ("😎", "Cool"), ("🤒", "Sick"), ("😭", "Cry")
    ]

    let quickCount: Int
    let selected: Set<String>
    let toggle: (String) -> Void
    @State private var hovered: String?

    var body: some View {
        let compact = quickCount > 0
        let columns = compact ? quickCount : 7
        let side: CGFloat = compact ? 28 : 36
        Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(0..<(compact ? 1 : Self.items.count / columns), id: \.self) { row in
                GridRow {
                    ForEach(0..<columns, id: \.self) { col in
                        let (emoji, name) = Self.items[row * columns + col]
                        let mine = selected.contains(emoji)
                        let label = mine ? "Remove \(name)" : name
                        Button { toggle(emoji) } label: {
                            Text(emoji).font(.system(size: compact ? 17 : 22))
                                .frame(width: side, height: side)
                                .background(mine ? TeamsPalette.brandTint : Color.clear, in: Circle())
                                .overlay(Circle().strokeBorder(mine ? TeamsPalette.brand : .clear))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .background(hovered == emoji ? Color.primary.opacity(0.09) : .clear, in: Circle())
                        .onHover { hovered = $0 ? emoji : nil }
                        .accessibilityLabel(label)
                        .help(label)
                    }
                }
            }
        }
        .padding(compact ? 0 : 10)
        .background(compact ? TeamsPalette.card : .clear, in: Capsule())
        .overlay(Capsule().strokeBorder(compact ? TeamsPalette.cardBorder : .clear))
    }
}
