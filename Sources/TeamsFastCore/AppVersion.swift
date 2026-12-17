import Foundation

public enum AppVersion {
    public static func formatVersion(latestTag: String?, commitsSinceTag: Int) -> String {
        let count = max(0, commitsSinceTag)
        let rawBase = (latestTag ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let base: String
        if rawBase.isEmpty {
            base = "0.0"
        } else if rawBase.hasPrefix("v") || rawBase.hasPrefix("V") {
            let stripped = String(rawBase.dropFirst())
            base = stripped.isEmpty ? "0.0" : stripped
        } else {
            base = rawBase
        }
        return "\(base)-\(count)"
    }

    public static func current(from bundle: Bundle = .main) -> String {
        if let value = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return "0.0-dev"
    }

    public static func quitMenuTitle(
        appName: String = "teams-fast",
        version: String? = nil,
        bundle: Bundle = .main
    ) -> String {
        let resolvedVersion = version ?? current(from: bundle)
        return "Quit \(appName) \(resolvedVersion)"
    }
}
