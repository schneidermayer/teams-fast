import Foundation

public struct MeetingHandoffRequest: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let url: URL
    public let accountID: AccountID
    public let accountDisplayName: String
    public let userDisplayName: String
    public let tenantName: String
    public let chatTitle: String

    public init(
        id: UUID = UUID(),
        url: URL,
        accountID: AccountID,
        accountDisplayName: String,
        userDisplayName: String,
        tenantName: String,
        chatTitle: String
    ) {
        self.id = id
        self.url = url
        self.accountID = accountID
        self.accountDisplayName = accountDisplayName
        self.userDisplayName = userDisplayName
        self.tenantName = tenantName
        self.chatTitle = chatTitle
    }
}

public enum MeetingHandoff {
    private static let permittedHosts: Set<String> = [
        "teams.microsoft.com",
        "teams.live.com",
    ]

    public static func isPermittedMeetingURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https",
              let host = url.host?.lowercased(), permittedHosts.contains(host)
        else {
            return false
        }
        let path = url.path.lowercased()
        return path.hasPrefix("/l/meetup-join/") || path.hasPrefix("/meet/")
    }

    public static func extractMeetingURL(from text: String) -> URL? {
        guard text.contains("https://") else { return nil }
        let tokens = text.split(whereSeparator: { $0.isWhitespace })
        for rawToken in tokens {
            let trimmed = String(rawToken).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?()[]<>\"'"))
            guard trimmed.lowercased().hasPrefix("https://"),
                  let url = URL(string: trimmed),
                  isPermittedMeetingURL(url)
            else {
                continue
            }
            return url
        }
        return nil
    }
}
