import AppKit
import Darwin
import Foundation
import SwiftUI
import TeamsFastCore

@MainActor
enum BenchmarkRunner {
    struct SessionMetrics: Codable {
        let label: String
        let accounts: Int
        let conversations: Int
        let totalMessages: Int
        let startupMs: Double?
        let firstRenderMs: Double
        let switchCPUMs: Double
        let switchMedianMs: Double
        let switchP95Ms: Double
        let searchMs: Double
        let physicalFootprintMB: Double
        let idleCPUPercent: Double?
    }

    static func run(idleSeconds: Int) {
        let executablePath = CommandLine.arguments[0]
        if CommandLine.arguments.contains("--check") {
            checkPerformance(executablePath)
            return
        }

        guard let oneSession = runChildSession(executablePath: executablePath, mode: "single", idleSeconds: idleSeconds),
              let twoSessions = runChildSession(executablePath: executablePath, mode: "dual", idleSeconds: idleSeconds)
        else {
            fputs("BenchmarkRunner: failed to execute isolated benchmark child sessions.\n", stderr)
            exit(1)
        }

        printReport(oneSession: oneSession, twoSessions: twoSessions, idleSeconds: idleSeconds)
    }

    private static func checkPerformance(_ executablePath: String) {
        var sessions: [SessionMetrics] = []
        var history: [Double] = []
        for _ in 0..<3 {
            guard let run = runChildSession(executablePath: executablePath, mode: "dual", idleSeconds: 0),
                  run.accounts == 2, run.conversations == 48, run.totalMessages == 5_760 else {
                fputs("Expected both accounts with 48 conversations and 5,760 messages.\n", stderr)
                exit(1)
            }
            sessions.append(run)
            history.append(measureLongHistory())
        }

        print("Offline release checks · median of 3 runs")
        var failed = false
        func check(_ label: String, _ samples: [Double], limit: Double) {
            let median = samples.sorted()[1]
            let passed = samples.allSatisfy { $0.isFinite && $0 > 0 } && median <= limit
            print("\(passed ? "PASS" : "FAIL") \(label) \(String(format: "%.2f", median)) / \(limit)")
            failed = failed || !passed
        }
        check("Launch to layout (ms)", sessions.map { $0.startupMs ?? 0 }, limit: 1_250)
        check("Chat switch p95 (ms)", sessions.map(\.switchP95Ms), limit: 160)
        check("Search (ms)", sessions.map(\.searchMs), limit: 15)
        check("Physical footprint (MiB)", sessions.map(\.physicalFootprintMB), limit: 160)
        check("Load and index 10,000 messages (ms)", history, limit: 3_000)
        if failed { exit(1) }
    }

    private static func measureLongHistory() -> Double {
        let seeds = DemoFixtures.makeBenchmarkSeeds(single: true, conversationsPerAccount: 1, messagesPerConversation: 10_000)
        let (app, _) = AppCoordinator.makeCoordinator(from: seeds)
        let workspace = app.orderedWorkspaces[0]
        let chat = ChatID("general")
        let start = ContinuousClock.now
        runAsyncSynchronously {
            await app.loadAll()
            while workspace.hasMoreMessages(for: chat) {
                let count = workspace.messages(for: chat).count
                await workspace.loadOlderMessages(for: chat)
                guard workspace.messages(for: chat).count > count else {
                    fputs("History pagination stalled.\n", stderr)
                    exit(1)
                }
            }
        }
        let timeline = workspace.timelineSnapshot(for: chat)
        guard timeline.rows.count == 10_000, timeline.rowIndexByMessageID.count == 10_000 else {
            fputs("Expected a complete 10,000-message timeline.\n", stderr)
            exit(1)
        }
        let elapsed = durationMs(ContinuousClock.now - start)
        app.removeAccount(workspace.accountID)
        return elapsed
    }

    static func runSingleProcessSession(mode: String, idleSeconds: Int) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let single = mode == "single"
        let metrics = measureSession(
            label: single ? "1 account (Cedar)" : "2 accounts (Cedar + Harbor)",
            seeds: DemoFixtures.makeBenchmarkSeeds(single: single),
            warmSwitches: 100,
            idleSeconds: idleSeconds
        )

        guard let data = try? JSONEncoder().encode(metrics) else { exit(1) }
        FileHandle.standardOutput.write(data)
    }

    private static func runChildSession(
        executablePath: String,
        mode: String,
        idleSeconds: Int
    ) -> SessionMetrics? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = ["--benchmark-session", mode, "--idle-seconds", String(idleSeconds)]

        let stdoutPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = FileHandle.standardError

        do {
            process.environment = ProcessInfo.processInfo.environment.merging(
                ["TEAMS_FAST_BENCH_START": String(ProcessInfo.processInfo.systemUptime)]
            ) { _, start in start }
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }

        guard process.terminationStatus == 0 else { return nil }
        let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        return try? JSONDecoder().decode(SessionMetrics.self, from: data)
    }

    private static func measureSession(
        label: String,
        seeds: [AccountSeed],
        warmSwitches: Int,
        idleSeconds: Int
    ) -> SessionMetrics {
        let clock = ContinuousClock()
        let start = clock.now

        let (coordinator, _) = AppCoordinator.makeCoordinator(from: seeds)
        runAsyncSynchronously {
            await coordinator.loadAll()
        }

        let rect = NSRect(x: 0, y: 0, width: 1220, height: 780)
        let window = NSWindow(
            contentRect: rect,
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        let hostingView = NSHostingView(rootView: MainWindowView(coordinator: coordinator))
        autoreleasepool {
            hostingView.frame = rect
            window.contentView = hostingView
            hostingView.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            hostingView.layoutSubtreeIfNeeded()
        }

        let firstRenderMs = durationMs(clock.now - start)
        let uptime = ProcessInfo.processInfo.systemUptime
        let startupMs = ProcessInfo.processInfo.environment["TEAMS_FAST_BENCH_START"]
            .flatMap(Double.init).map { (uptime - $0) * 1000 }

        let targets = coordinator.orderedWorkspaces.flatMap { workspace in
            workspace.conversations.map { (workspace, $0.chatID) }
        }

        func show(_ target: (AccountWorkspace, ChatID)) {
            coordinator.selectAccount(target.0.accountID)
            target.0.selectConversation(target.1)
            hostingView.layoutSubtreeIfNeeded()
        }

        for target in targets.prefix(5) {
            autoreleasepool { show(target) }
        }

        var switchSamplesMs: [Double] = []
        switchSamplesMs.reserveCapacity(warmSwitches)
        let cpuBeforeSwitches = processCPUTimeSeconds()
        for step in 0..<warmSwitches {
            autoreleasepool {
                let target = targets[(step * 7 + 3) % targets.count]
                let start = clock.now
                show(target)
                switchSamplesMs.append(durationMs(clock.now - start))
            }
        }

        let switchCPUMs = (processCPUTimeSeconds() - cpuBeforeSwitches) * 1000 / Double(warmSwitches)
        switchSamplesMs.sort()
        let medianMs = percentile(switchSamplesMs, p: 0.50)
        let p95Ms = percentile(switchSamplesMs, p: 0.95)

        let searchStart = clock.now
        let results = coordinator.searchMessages(matching: "isolated workspace", scope: .allWorkspaces, limit: 60)
        let searchMs = durationMs(clock.now - searchStart)
        guard results.count == 60 else {
            fputs("Expected 60 benchmark search results.\n", stderr)
            exit(1)
        }

        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let footprintMB = currentPhysicalFootprintMB()

        let idleCPUPercent: Double?
        if idleSeconds > 0 {
            let cpuStart = processCPUTimeSeconds()
            let wallStart = clock.now
            RunLoop.main.run(until: Date().addingTimeInterval(Double(idleSeconds)))
            let wallElapsed = durationMs(clock.now - wallStart) / 1000
            let cpuElapsed = max(0, processCPUTimeSeconds() - cpuStart)
            idleCPUPercent = wallElapsed > 0 ? (cpuElapsed / wallElapsed) * 100.0 : 0
        } else {
            idleCPUPercent = nil
        }

        let totalConversations = coordinator.orderedWorkspaces.reduce(0) { $0 + $1.conversations.count }
        let totalMessages = coordinator.orderedWorkspaces.reduce(0) { acc, workspace in
            acc + workspace.messagesByChat.values.reduce(0) { $0 + $1.count }
        }

        for accountID in coordinator.accountOrder {
            coordinator.removeAccount(accountID)
        }
        window.contentView = nil

        return SessionMetrics(
            label: label,
            accounts: seeds.count,
            conversations: totalConversations,
            totalMessages: totalMessages,
            startupMs: startupMs,
            firstRenderMs: firstRenderMs,
            switchCPUMs: switchCPUMs,
            switchMedianMs: medianMs,
            switchP95Ms: p95Ms,
            searchMs: searchMs,
            physicalFootprintMB: footprintMB,
            idleCPUPercent: idleCPUPercent
        )
    }

    private static func durationMs(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1000.0 + Double(components.attoseconds) / 1e15
    }

    private static func percentile(_ sorted: [Double], p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let idx = min(sorted.count - 1, max(0, Int(ceil(p * Double(sorted.count))) - 1))
        return sorted[idx]
    }

    private static func currentPhysicalFootprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / (1024.0 * 1024.0)
    }

    private static func processCPUTimeSeconds() -> Double {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
        let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000.0
        let sys = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000.0
        return user + sys
    }

    private static func sysctlString(_ name: String) -> String {
        var size: size_t = 0
        sysctlbyname(name, nil, &size, nil, 0)
        guard size > 0 else { return "Unknown" }
        var buffer = [CChar](repeating: 0, count: size)
        sysctlbyname(name, &buffer, &size, nil, 0)
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func revision() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["describe", "--always", "--dirty", "--tags"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return "working-tree" }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let commit = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return commit.isEmpty ? "working-tree" : commit
        } catch {
            return "working-tree"
        }
    }

    private static func printReport(
        oneSession: SessionMetrics,
        twoSessions: SessionMetrics,
        idleSeconds: Int
    ) {
        let cpu = sysctlString("machdep.cpu.brand_string")
        let ramGB = Double(ProcessInfo.processInfo.physicalMemory) / (1024.0 * 1024.0 * 1024.0)
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        let commit = revision()

        print("teams-fast Offline Benchmark (isolated processes)")
        print("==============================================")
        print("Build:   \(commit)")
        print("Machine: \(cpu), \(String(format: "%.0f", ramGB)) GB RAM")
        print("macOS:   \(osVersion)")
        print("Idle window: \(idleSeconds)s, Warm switches: 100")
        print("")
        for m in [oneSession, twoSessions] {
            print("\(m.label) — \(m.conversations) conversations, \(m.totalMessages) messages")
            if let startup = m.startupMs {
                print("  Launch to layout:    \(String(format: "%.2f", startup)) ms")
            }
            print("  First chat layout:   \(String(format: "%.2f", m.firstRenderMs)) ms")
            print("  Warm switch median:  \(String(format: "%.2f", m.switchMedianMs)) ms")
            print("  Warm switch p95:     \(String(format: "%.2f", m.switchP95Ms)) ms")
            print("  CPU per switch:      \(String(format: "%.2f", m.switchCPUMs)) ms")
            print("  Local search (all):  \(String(format: "%.2f", m.searchMs)) ms")
            print("  Physical footprint:  \(String(format: "%.1f", m.physicalFootprintMB)) MiB")
            if let cpu = m.idleCPUPercent {
                print("  Idle CPU (\(idleSeconds)s):       \(String(format: "%.2f", cpu))%")
            }
            print("")
        }
    }
}
