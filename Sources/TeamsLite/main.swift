import Foundation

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
} else if arguments.contains("--snapshot") {
    let outputPath = value(after: "--snapshot") ?? "docs/assets/demo-window.png"
    exit(SnapshotRenderer.render(to: outputPath) ? 0 : 1)
} else {
    TeamsLiteApp.main()
}
