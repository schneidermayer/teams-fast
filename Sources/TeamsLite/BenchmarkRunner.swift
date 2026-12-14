import AppKit
import Darwin
import Foundation
import SwiftUI
import TeamsLiteCore

@MainActor
enum BenchmarkRunner {
    struct SessionMetrics: Codable {
        let label: String
        let accounts: Int
        let conversations: Int
        let totalMessages: Int
        let firstRenderMs: Double
        let switchMedianMs: Double
        let switchP95Ms: Double
        let searchMs: Double
        let physicalFootprintMB: Double
        let idleCPUPercent: Double
    }

    static func run(idleSeconds: Int) {
        let executablePath = CommandLine.arguments[0]

        guard let oneSession = runChildSession(executablePath: executablePath, mode: "single", idleSeconds: idleSeconds),
              let twoSessions = runChildSession(executablePath: executablePath, mode: "dual", idleSeconds: idleSeconds)
        else {
            fputs("BenchmarkRunner: failed to execute isolated benchmark child sessions.\n", stderr)
            exit(1)
        }

        printReport(oneSession: oneSession, twoSessions: twoSessions, idleSeconds: idleSeconds)
    }

    static func runSingleProcessSession(mode: String, idleSeconds: Int) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let conversationsPerAccount = 24
        let messagesPerConversation = 120
        let pair = DemoFixtures.makeBenchmarkPair(
            conversationsPerAccount: conversationsPerAccount,
            messagesPerConversation: messagesPerConversation
        )

        let metrics: SessionMetrics
        if mode == "single" {
            metrics = measureSession(
                label: "1 account (Cedar)",
                seeds: [pair.cedar],
                warmSwitches: 100,
                idleSeconds: idleSeconds
            )
        } else {
            metrics = measureSession(
                label: "2 accounts (Cedar + Harbor)",
                seeds: [pair.cedar, pair.harbor],
                warmSwitches: 100,
                idleSeconds: idleSeconds
            )
        }

        if let data = try? JSONEncoder().encode(metrics),
           let json = String(data: data, encoding: .utf8)
        {
            print(json)
        }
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
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }

        guard process.terminationStatus == 0 else { return nil }
        let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8)?
            .split(separator: "\n")
            .last
            .map(String.init),
              let jsonData = output.data(using: .utf8)
        else {
            return nil
        }
        return try? JSONDecoder().decode(SessionMetrics.self, from: jsonData)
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

        // Build deterministic switch targets across all accounts and conversations.
        var targets: [(AccountID, ChatID)] = []
        for workspace in coordinator.orderedWorkspaces {
            for conversation in workspace.conversations {
                targets.append((workspace.accountID, conversation.chatID))
            }
        }

        // Warm-up 5 switches before timing.
        for idx in 0..<min(5, targets.count) {
            autoreleasepool {
                let (accountID, chatID) = targets[idx]
                coordinator.selectAccount(accountID)
                coordinator.workspaces[accountID]?.selectConversation(chatID)
                hostingView.layoutSubtreeIfNeeded()
            }
        }

        var switchSamplesMs: [Double] = []
        switchSamplesMs.reserveCapacity(warmSwitches)
        for step in 0..<warmSwitches {
            autoreleasepool {
                let (accountID, chatID) = targets[(step * 7 + 3) % targets.count]
                let t0 = clock.now
                coordinator.selectAccount(accountID)
                coordinator.workspaces[accountID]?.selectConversation(chatID)
                hostingView.layoutSubtreeIfNeeded()
                let t1 = clock.now
                switchSamplesMs.append(durationMs(t1 - t0))
            }
        }

        switchSamplesMs.sort()
        let medianMs = percentile(switchSamplesMs, p: 0.50)
        let p95Ms = percentile(switchSamplesMs, p: 0.95)

        // Measure local message search across all loaded messages.
        let searchStart = clock.now
        _ = coordinator.searchMessages(matching: "isolated workspace", scope: .allWorkspaces, limit: 60)
        let searchMs = durationMs(clock.now - searchStart)

        // Drain pending run-loop autorelease work before sampling steady-state physical footprint.
        RunLoop.main.run(until: Date())
        let footprintMB = currentPhysicalFootprintMB()

        // Measure idle CPU over idleSeconds while keeping window & workspaces alive in the run loop.
        let idleCPUPercent: Double
        if idleSeconds > 0 {
            let cpuStart = processCPUTimeSeconds()
            let wallStart = clock.now
            let deadline = Date().addingTimeInterval(Double(idleSeconds))
            while Date() < deadline {
                RunLoop.main.run(mode: .default, before: min(deadline, Date().addingTimeInterval(0.25)))
            }
            let wallElapsed = durationSeconds(clock.now - wallStart)
            let cpuElapsed = max(0, processCPUTimeSeconds() - cpuStart)
            idleCPUPercent = wallElapsed > 0 ? (cpuElapsed / wallElapsed) * 100.0 : 0
        } else {
            idleCPUPercent = 0
        }

        let totalConversations = seeds.reduce(0) { $0 + $1.conversations.count }
        let totalMessages = seeds.reduce(0) { acc, seed in
            acc + seed.messagesByChat.values.reduce(0) { $0 + $1.count }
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
            firstRenderMs: firstRenderMs,
            switchMedianMs: medianMs,
            switchP95Ms: p95Ms,
            searchMs: searchMs,
            physicalFootprintMB: footprintMB,
            idleCPUPercent: idleCPUPercent
        )
    }

    private static func runAsyncSynchronously(_ operation: @escaping @MainActor () async -> Void) {
        var finished = false
        Task { @MainActor in
            await operation()
            finished = true
        }
        while !finished {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005))
        }
    }

    private static func durationMs(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1000.0 + Double(components.attoseconds) / 1e15
    }

    private static func durationSeconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) + Double(components.attoseconds) / 1e18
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

    private static func gitCommitShortSHA() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["rev-parse", "--short", "HEAD"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return "working-tree" }
            let raw = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (raw?.isEmpty == false) ? raw! : "working-tree"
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
        let commit = gitCommitShortSHA()

        print("teams-lite Offline Benchmark (isolated processes)")
        print("==============================================")
        print("Commit:  \(commit)")
        print("Machine: \(cpu), \(String(format: "%.0f", ramGB)) GB RAM")
        print("macOS:   \(osVersion)")
        print("Idle window: \(idleSeconds)s, Warm switches: 100")
        print("")
        for m in [oneSession, twoSessions] {
            print("\(m.label) — \(m.conversations) conversations, \(m.totalMessages) messages")
            print("  First rendered chat: \(String(format: "%.2f", m.firstRenderMs)) ms")
            print("  Warm switch median:  \(String(format: "%.2f", m.switchMedianMs)) ms")
            print("  Warm switch p95:     \(String(format: "%.2f", m.switchP95Ms)) ms")
            print("  Local search (all):  \(String(format: "%.2f", m.searchMs)) ms")
            print("  Physical footprint:  \(String(format: "%.1f", m.physicalFootprintMB)) MB")
            print("  Idle CPU (\(idleSeconds)s):       \(String(format: "%.2f", m.idleCPUPercent))%")
            print("")
        }
    }
}
