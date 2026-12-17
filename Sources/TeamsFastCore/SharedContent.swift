import Foundation

struct SharedFile: Decodable {
    let name: String?
    let fileName: String?
    let contentType: String?

    static func append(_ files: [SharedFile]?, to text: String) -> String {
        guard let files, !files.isEmpty else { return text }
        var result = text
        for file in files {
            guard file.contentType == nil || file.contentType == "reference",
                  let name = (file.name ?? file.fileName)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty else { continue }
            if !result.isEmpty { result += "\n" }
            result += "[File] " + name
        }
        return result
    }
}

public enum SharedContent {
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    public static func links(in text: String) -> [(range: NSRange, url: URL)] {
        guard text.contains("://") || text.localizedCaseInsensitiveContains("www."), let detector else { return [] }
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let url = match.url, ["http", "https"].contains(url.scheme?.lowercased()),
                  url.host != nil, url.user == nil, url.password == nil else { return nil }
            return (match.range, url)
        }
    }

    public static func messageURL(_ key: MessageKey, in chat: Conversation, profile: AccountProfile) -> URL? {
        guard key.conversationKey == chat.key, key.accountID == profile.id, chat.kind != .channel,
              key.chatID.rawValue.wholeMatch(of: /19:[A-Za-z0-9._@=-]+/) != nil,
              key.messageID.rawValue.wholeMatch(of: /[0-9]+/) != nil,
              UUID(uuidString: profile.tenantID.rawValue) != nil else { return nil }
        var link = URLComponents(string: "https://teams.microsoft.com")!
        link.path = "/l/message/\(key.chatID.rawValue)/\(key.messageID.rawValue)"
        link.queryItems = [
            URLQueryItem(name: "context", value: #"{"contextType":"chat"}"#),
            URLQueryItem(name: "tenantId", value: profile.tenantID.rawValue)
        ]
        return link.url
    }
}
