import AppKit
import SwiftUI
import TeamsFastCore

enum TeamsPalette {
    private static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    static let brandNS = dynamic(
        light: NSColor(red: 0.357, green: 0.373, blue: 0.780, alpha: 1),
        dark: NSColor(red: 0.498, green: 0.522, blue: 0.961, alpha: 1)
    )
    static let brandTintNS = dynamic(
        light: NSColor(red: 0.910, green: 0.922, blue: 0.980, alpha: 1),
        dark: NSColor(red: 0.169, green: 0.180, blue: 0.290, alpha: 1)
    )
    static let chromeNS = dynamic(
        light: NSColor(red: 0.922, green: 0.922, blue: 0.933, alpha: 1),
        dark: NSColor(red: 0.110, green: 0.110, blue: 0.122, alpha: 1)
    )
    static let sidebarNS = dynamic(
        light: NSColor(red: 0.961, green: 0.961, blue: 0.969, alpha: 1),
        dark: NSColor(red: 0.141, green: 0.141, blue: 0.153, alpha: 1)
    )
    static let canvasNS = dynamic(
        light: NSColor(red: 0.961, green: 0.961, blue: 0.969, alpha: 1),
        dark: NSColor(red: 0.122, green: 0.122, blue: 0.133, alpha: 1)
    )
    static let cardNS = dynamic(
        light: NSColor.white,
        dark: NSColor(red: 0.165, green: 0.165, blue: 0.180, alpha: 1)
    )
    static let cardBorderNS = dynamic(
        light: NSColor.black.withAlphaComponent(0.08),
        dark: NSColor.white.withAlphaComponent(0.10)
    )
    static let presenceOnlineNS = NSColor(red: 0.075, green: 0.631, blue: 0.055, alpha: 1)

    static func avatarTint(_ name: String) -> NSColor {
        let colors: [NSColor] = [.systemIndigo, .systemTeal, .systemPurple, .systemPink, .systemBrown, .systemBlue, brandNS]
        let tint = colors[name.utf8.reduce(0) { $0 + Int($1) } % colors.count]
        return tint.blended(withFraction: 0.25, of: .labelColor) ?? tint
    }

    static var brand: Color { Color(nsColor: brandNS) }
    static var brandTint: Color { Color(nsColor: brandTintNS) }
    static var chrome: Color { Color(nsColor: chromeNS) }
    static var sidebar: Color { Color(nsColor: sidebarNS) }
    static var canvas: Color { Color(nsColor: canvasNS) }
    static var card: Color { Color(nsColor: cardNS) }
    static var cardBorder: Color { Color(nsColor: cardBorderNS) }
    static var presenceOnline: Color { Color(nsColor: presenceOnlineNS) }
}

extension AccountBadgeTone {
    var color: Color { Color(nsColor: nsColor) }

    var nsColor: NSColor {
        switch self {
        case .pine: return NSColor(red: 0.14, green: 0.56, blue: 0.39, alpha: 1)
        case .cobalt: return NSColor(red: 0.18, green: 0.45, blue: 0.84, alpha: 1)
        case .amber: return NSColor(red: 0.85, green: 0.52, blue: 0.12, alpha: 1)
        case .plum: return NSColor(red: 0.56, green: 0.31, blue: 0.72, alpha: 1)
        }
    }
}

extension WorkspaceSection {
    var symbolName: String {
        switch self {
        case .activity: "bell"
        case .chat: "bubble.left.and.bubble.right"
        case .direct: "person"
        case .groups: "person.2"
        case .meetings: "video"
        case .channels: "person.3"
        case .calendar: "calendar"
        case .mail: "envelope"
        case .calls: "phone"
        }
    }
}

extension ConversationKind {
    var symbolName: String {
        switch self {
        case .direct: return "person.circle"
        case .group: return "person.2"
        case .channel: return "number"
        }
    }
}

extension Conversation {
    var iconPairedTitle: String {
        kind == .channel && title.hasPrefix("#") ? String(title.dropFirst()) : title
    }
}

extension MailFolderKind {
    var symbolName: String {
        switch self {
        case .inbox: return "tray"
        case .sent: return "paperplane"
        case .drafts: return "doc.text"
        case .archive: return "archivebox"
        case .junk: return "exclamationmark.octagon"
        case .trash: return "trash"
        case .custom: return "folder"
        }
    }
}

extension CalendarResponseStatus {
    var symbolName: String {
        switch self {
        case .accepted, .organizer: return "checkmark.circle.fill"
        case .tentative: return "questionmark.circle.fill"
        case .declined: return "xmark.circle.fill"
        case .none: return "circle"
        }
    }

    var tintColor: Color {
        switch self {
        case .accepted, .organizer: return TeamsPalette.presenceOnline
        case .tentative: return .orange
        case .declined: return .red
        case .none: return .secondary
        }
    }
}

enum FocusTarget: Hashable {
    case sidebar
    case composer
    case quickSwitcher
    case messageSearch
}

func initials(for name: String) -> String {
    let parts = name.split(whereSeparator: { $0.isWhitespace || $0 == "#" })
    let chars = parts.prefix(2).compactMap(\.first)
    return chars.isEmpty ? "?" : chars.map { String($0).uppercased() }.joined()
}

struct AvatarBadgeView: View {
    let name: String
    var size: CGFloat = 28
    var tint: Color = TeamsPalette.brand

    var body: some View {
        Circle()
            .fill(tint.opacity(0.16))
            .overlay {
                Text(initials(for: name))
                    .font(.system(size: size * 0.38, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: size, height: size)
    }
}

struct CountBadge: View {
    let count: Int
    var color: Color = TeamsPalette.brand

    var body: some View {
        if count > 0 {
            Text(count > 99 ? "99+" : "\(count)")
                .font(.system(size: 10, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 5.5)
                .padding(.vertical, 1.5)
                .background(color, in: Capsule())
        }
    }
}

private struct PresenceBadge: View {
    let status: UserPresence
    let size: CGFloat

    private var symbol: String {
        switch status {
        case .available: "checkmark.circle.fill"
        case .busy: "circle.fill"
        case .doNotDisturb: "minus.circle.fill"
        case .away, .beRightBack: "clock.fill"
        case .offline, .unknown: "xmark.circle"
        }
    }

    private var tint: Color {
        switch status {
        case .available: TeamsPalette.presenceOnline
        case .busy, .doNotDisturb: .red
        case .away, .beRightBack: .orange
        case .offline, .unknown: .gray
        }
    }

    var body: some View {
        if status != .unknown {
            Image(systemName: symbol)
                .resizable().scaledToFit()
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(.white, in: Circle())
                .padding(1.5)
                .background(TeamsPalette.card, in: Circle())
                .offset(x: 2, y: 2)
                .help(status.title)
        }
    }
}

struct ProfileAvatar: View {
    let workspace: AccountWorkspace
    let userID: UserID?
    let name: String
    let size: CGFloat
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: size, height: size).clipShape(Circle())
            } else {
                AvatarBadgeView(name: name, size: size, tint: userID == workspace.profile.userID
                                ? workspace.profile.badgeTone.color : Color(nsColor: TeamsPalette.avatarTint(name)))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let userID {
                PresenceBadge(status: workspace.presence(for: userID), size: max(10, size * 0.37))
            }
        }
        .task(id: workspace.canLoadPhotos ? userID : nil) {
            image = nil
            guard let userID, let data = await workspace.profilePhoto(for: userID), !Task.isCancelled else { return }
            image = NSImage(data: data)
        }
        .accessibilityHidden(true)
    }
}

struct ChannelPicture: View {
    let workspace: AccountWorkspace
    let channel: Conversation
    let size: CGFloat
    @State private var image: NSImage?

    var body: some View {
        let name = channel.subtitle ?? channel.iconPairedTitle
        let colors = [TeamsPalette.brand, Color.teal, .purple, .indigo, .brown, .blue]
        let color = colors[name.utf8.reduce(0) { $0 + Int($1) } % colors.count]
        ZStack {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Rectangle().fill(color.gradient)
                Text(initials(for: name))
                    .font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22))
        .task(id: workspace.canLoadPhotos ? channel.teamID : nil) {
            image = nil
            guard let teamID = channel.teamID, let data = await workspace.teamPhoto(for: teamID),
                  !Task.isCancelled else { return }
            image = NSImage(data: data)
        }
        .accessibilityHidden(true)
    }
}
