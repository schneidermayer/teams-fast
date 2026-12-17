import AppKit
import Foundation
import SwiftUI
import TeamsLiteCore

@MainActor
enum SnapshotRenderer {
    static func render(to outputPath: String, section: WorkspaceSection = .chat) -> Bool {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let (coordinator, _) = AppCoordinator.makeDemoCoordinator()
        runAsyncSynchronously {
            await coordinator.loadAll()
            if let cedar = coordinator.orderedWorkspaces.first {
                cedar.setDraftText(
                    "Checking warm switch numbers now — will follow up shortly.",
                    for: ChatID("dm-elena")
                )
                if section == .chat || section == .channels {
                    cedar.selectConversation(ChatID("general"))
                } else {
                    cedar.showSection(section)
                    if let chat = cedar.conversations.first(where: section.includes) {
                        cedar.selectConversation(chat.chatID)
                    }
                }
            }
            if section == .chat || section == .channels || section == .activity {
                await coordinator.injectDemoMessageIntoOtherAccount()
                try? await Task.sleep(for: .milliseconds(80))
            }
        }

        let size = NSSize(width: 1220, height: 780)
        let rect = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: rect,
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .aqua)

        let hostingView = NSHostingView(rootView: MainWindowView(coordinator: coordinator))
        hostingView.frame = rect
        window.contentView = hostingView

        // Pump the run loop briefly so SwiftUI and NSTableView complete layout and observation passes.
        for _ in 0..<6 {
            hostingView.layoutSubtreeIfNeeded()
            hostingView.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }

        guard let rep = hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds) else {
            fputs("SnapshotRenderer: failed to allocate bitmap representation.\n", stderr)
            return false
        }
        hostingView.cacheDisplay(in: hostingView.bounds, to: rep)

        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            fputs("SnapshotRenderer: failed to encode PNG.\n", stderr)
            return false
        }

        let url = URL(fileURLWithPath: outputPath)
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try pngData.write(to: url)
            print("Saved snapshot to \(url.path) (\(rep.pixelsWide)x\(rep.pixelsHigh) px)")
            return true
        } catch {
            fputs("SnapshotRenderer: failed to write file: \(error)\n", stderr)
            return false
        }
    }
}
