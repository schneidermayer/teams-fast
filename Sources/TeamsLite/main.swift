import Foundation
import TeamsLiteCore

let arguments = Array(CommandLine.arguments.dropFirst())

if let sessionFlagIndex = arguments.firstIndex(of: "--benchmark-session"),
   sessionFlagIndex + 1 < arguments.count
{
    let mode = arguments[sessionFlagIndex + 1]
    var idleSeconds = 10
    if let flagIndex = arguments.firstIndex(of: "--idle-seconds"),
       flagIndex + 1 < arguments.count,
       let parsed = Int(arguments[flagIndex + 1]),
       parsed >= 0
    {
        idleSeconds = parsed
    }
    MainActor.assumeIsolated {
        BenchmarkRunner.runSingleProcessSession(mode: mode, idleSeconds: idleSeconds)
    }
    exit(0)
} else if arguments.contains("--benchmark") {
    var idleSeconds = 10
    if let flagIndex = arguments.firstIndex(of: "--idle-seconds"),
       flagIndex + 1 < arguments.count,
       let parsed = Int(arguments[flagIndex + 1]),
       parsed >= 0
    {
        idleSeconds = parsed
    }
    MainActor.assumeIsolated {
        BenchmarkRunner.run(idleSeconds: idleSeconds)
    }
    exit(0)
} else if let snapIndex = arguments.firstIndex(of: "--snapshot") {
    let outputPath: String
    if snapIndex + 1 < arguments.count {
        outputPath = arguments[snapIndex + 1]
    } else {
        outputPath = "docs/assets/demo-window.png"
    }
    MainActor.assumeIsolated {
        let ok = SnapshotRenderer.render(to: outputPath)
        exit(ok ? 0 : 1)
    }
} else {
    TeamsLiteApp.main()
}
