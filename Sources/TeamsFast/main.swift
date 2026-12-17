import Foundation
import TeamsFastCore

private let arguments = CommandLine.arguments.dropFirst()

@MainActor
private func value(after option: String) -> String? {
    guard let index = arguments.firstIndex(of: option) else { return nil }
    return arguments.suffix(from: index + 1).first
}

// Snapshot and benchmark windows need the main run loop during setup.
@MainActor
func runAsyncSynchronously(_ operation: @escaping @MainActor () async -> Void) {
    var finished = false
    Task {
        await operation()
        finished = true
    }
    while !finished {
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005))
    }
}

let session = value(after: "--benchmark-session")
if session != nil || arguments.contains("--benchmark") {
    let seconds = value(after: "--idle-seconds").flatMap(Int.init) ?? 10
    let idle = seconds >= 0 ? seconds : 10
    if let session {
        BenchmarkRunner.runSingleProcessSession(mode: session, idleSeconds: idle)
    } else {
        BenchmarkRunner.run(idleSeconds: idle)
    }
} else if arguments.contains("--export-icon") {
    let outputPath = value(after: "--export-icon") ?? "AppIcon.png"
    exit(AppIcon.writePNG(to: outputPath, size: 1024) ? 0 : 1)
} else if arguments.contains("--snapshot") {
    let rawPath = value(after: "--snapshot")
    let outputPath = (rawPath != nil && !rawPath!.hasPrefix("--")) ? rawPath! : "docs/assets/demo-window.png"
    let section = value(after: "--section").flatMap { WorkspaceSection(rawValue: $0.lowercased()) } ?? .chat
    exit(SnapshotRenderer.render(to: outputPath, section: section) ? 0 : 1)
} else {
    TeamsFastApp.main()
}
