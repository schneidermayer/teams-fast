import Testing
@testable import TeamsFastCore

@Suite("App Version Formatting and Quit Menu Title")
struct AppVersionTests {
    @Test("Formats version as <latest release tag>-<commits since latest tag>")
    func formatsVersionFromTagAndCommitCount() {
        #expect(AppVersion.formatVersion(latestTag: "1.0", commitsSinceTag: 25) == "1.0-25")
        #expect(AppVersion.formatVersion(latestTag: "v1.0", commitsSinceTag: 25) == "1.0-25")
        #expect(AppVersion.formatVersion(latestTag: "2.3.1", commitsSinceTag: 0) == "2.3.1-0")
        #expect(AppVersion.formatVersion(latestTag: nil, commitsSinceTag: 5) == "0.0-5")
        #expect(AppVersion.formatVersion(latestTag: "", commitsSinceTag: 3) == "0.0-3")
    }

    @Test("Quit menu title includes app name and version number")
    func formatsQuitMenuTitle() {
        #expect(AppVersion.quitMenuTitle(version: "1.0-25") == "Quit teams-fast 1.0-25")
        #expect(AppVersion.quitMenuTitle(appName: "teams-fast", version: "1.0-25") == "Quit teams-fast 1.0-25")
        #expect(AppVersion.quitMenuTitle(appName: "BestApp", version: "1.0-25") == "Quit BestApp 1.0-25")
    }
}
