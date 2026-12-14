import AppKit
import SwiftUI
import TeamsLiteCore

extension AccountBadgeTone {
    var color: Color {
        switch self {
        case .pine:
            return Color(red: 0.14, green: 0.56, blue: 0.39)
        case .cobalt:
            return Color(red: 0.18, green: 0.45, blue: 0.84)
        case .amber:
            return Color(red: 0.85, green: 0.52, blue: 0.12)
        case .plum:
            return Color(red: 0.56, green: 0.31, blue: 0.72)
        }
    }

    var nsColor: NSColor {
        switch self {
        case .pine:
            return NSColor(red: 0.14, green: 0.56, blue: 0.39, alpha: 1)
        case .cobalt:
            return NSColor(red: 0.18, green: 0.45, blue: 0.84, alpha: 1)
        case .amber:
            return NSColor(red: 0.85, green: 0.52, blue: 0.12, alpha: 1)
        case .plum:
            return NSColor(red: 0.56, green: 0.31, blue: 0.72, alpha: 1)
        }
    }
}

extension ConversationKind {
    var symbolName: String {
        switch self {
        case .direct:
            return "person.circle"
        case .group:
            return "person.2"
        case .channel:
            return "number"
        }
    }
}

extension Conversation {
    /// Strips a leading `#` when displayed directly beside the `number` SF Symbol.
    var iconPairedTitle: String {
        if kind == .channel, title.hasPrefix("#") {
            return String(title.dropFirst())
        }
        return title
    }
}

enum FocusTarget: Hashable {
    case sidebar
    case composer
    case quickSwitcher
    case messageSearch
}

enum ReactionPalette {
    static let quickEmojis: [String] = ["👍", "❤️", "🎉", "👀", "🚀", "🙏"]
}
