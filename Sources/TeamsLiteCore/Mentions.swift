import Foundation

public struct Mention: Identifiable, Equatable, Codable, Sendable {
    public let userID: UserID
    public let displayName: String
    public var id: UserID { userID }
    public var text: String { "@" + displayName }
    // Character offset in the plain draft distinguishes people with the same name.
    var offset: Int?

    public init(userID: UserID, displayName: String) {
        self.userID = userID
        self.displayName = displayName
    }
}

extension DraftState {
    public var mentionQuery: String? {
        guard let at = text.lastIndex(of: "@"), at == text.startIndex || text[text.index(before: at)].isWhitespace else { return nil }
        if let offset = mentions?.last?.offset, offset == text.distance(from: text.startIndex, to: at) { return nil }
        let query = text[text.index(after: at)...]
        return query.contains(where: \.isWhitespace) ? nil : String(query)
    }

    mutating func insert(_ person: Mention) {
        guard mentionQuery != nil, let at = text.lastIndex(of: "@") else { return }
        var mention = person
        mention.offset = text.distance(from: text.startIndex, to: at)
        text.replaceSubrange(at..., with: mention.text + " ")
        mentions = (mentions ?? []) + [mention]
    }

    mutating func edit(_ newText: String) {
        defer { text = newText }
        guard let mentions, !mentions.isEmpty else { return }
        let prefix = text.commonPrefix(with: newText).count
        let suffix = zip(text.dropFirst(prefix).reversed(), newText.dropFirst(prefix).reversed())
            .prefix(while: ==).count
        let delta = newText.count - text.count
        self.mentions = mentions.compactMap { original in
            guard let offset = original.offset else { return nil }
            let end = offset + original.text.count
            let start: Int
            if end <= prefix {
                start = offset
            } else if offset >= text.count - suffix {
                start = offset + delta
            } else {
                return nil
            }
            let after = newText.dropFirst(start + original.text.count).first
            guard after?.isLetter != true, after?.isNumber != true else { return nil }
            var moved = original
            moved.offset = start
            return moved
        }
    }
}

extension Array where Element == Mention {
    func htmlBody(_ text: String, native: Bool = false) -> String {
        func escape(_ value: Substring) -> String {
            value.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\n", with: "<br>")
        }
        var body = ""
        var cursor = text.startIndex
        for (index, mention) in enumerated() {
            let start = mention.offset.map { text.dropFirst(Swift.max(0, $0)).startIndex } ?? cursor
            guard start >= cursor, let range = text.range(of: mention.text, range: start..<text.endIndex) else { continue }
            body += escape(text[cursor..<range.lowerBound])
            let name = escape(mention.displayName[...])
            body += native
                ? #"<span itemscope itemtype="http://schema.skype.com/Mention" itemid="\#(index)">@\#(name)</span>"#
                : #"<at id="\#(index)">\#(name)</at>"#
            cursor = range.upperBound
        }
        return body + escape(text[cursor...])
    }
}
