import Foundation

public enum TeamsCall {
    public static func link(to recipients: [String], video: Bool, tenant: TenantID) -> URL? {
        let users = recipients.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !users.isEmpty, users.allSatisfy({ $0.wholeMatch(of: /[^\s@,;]+@[^\s@,;]+/) != nil }) else {
            return nil
        }
        var link = URLComponents(string: "https://teams.microsoft.com/l/call/0/0")!
        var items = [URLQueryItem(name: "users", value: users.joined(separator: ","))]
        if video { items.append(URLQueryItem(name: "withVideo", value: "true")) }
        if UUID(uuidString: tenant.rawValue) != nil {
            items.append(URLQueryItem(name: "tenantId", value: tenant.rawValue))
        }
        link.queryItems = items
        link.percentEncodedQuery = link.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return link.url
    }
}
