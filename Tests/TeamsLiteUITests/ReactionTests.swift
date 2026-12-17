import AppKit
import SwiftUI
import Testing
import TeamsLiteCore
@testable import TeamsLite

@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["TEAMS_LITE_UI_TESTS"] == "1"))
@MainActor
struct ReactionTests {
    @Test("Hover the message, cross the row boundary, react, and remove the chip")
    func hoverAndReact() async throws {
        _ = NSApplication.shared
        let (app, _) = AppCoordinator.makeDemoCoordinator()
        await app.loadAll()
        let cedar = try #require(app.selectedWorkspace)
        let harbor = try #require(app.orderedWorkspaces.last)
        let chat = ChatID("general")
        cedar.selectConversation(chat)
        let start = harbor.messages(for: chat)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 780),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: MainWindowView(coordinator: app))
        window.contentView = host
        defer { window.close() }

        func rendered<T>(_ find: () -> T?) async throws -> T {
            let deadline = ContinuousClock.now + .seconds(2)
            repeat {
                host.layoutSubtreeIfNeeded()
                if let value = find() { return value }
                try await Task.sleep(for: .milliseconds(10))
            } while ContinuousClock.now < deadline
            return try #require(find())
        }
        let scroll = try await rendered { host.firstSubview(TimelineScrollView.self) }
        let table = try #require(scroll.documentView as? NSTableView)
        let row = try #require(cedar.timelineSnapshot(for: chat).rowIndexByMessageID[MessageID("m1-r1")])
        let cell = try await rendered { table.view(atColumn: 0, row: row, makeIfNecessary: false) }
        let label = try #require(cell.subviews.compactMap { $0 as? NSTextField }.first { $0.isSelectable })
        let text = scroll.convert(label.bounds, from: label)
        #expect(scroll.bounds.contains(text))
        scroll.updateHover(at: NSPoint(x: 2, y: text.midY))
        #expect(scroll.firstSubview(ReactionBar.self) == nil)
        let motion = try #require(NSEvent.mouseEvent(
            with: .mouseMoved, location: scroll.convert(NSPoint(x: text.midX, y: text.midY), to: nil),
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 0, pressure: 0
        ))
        scroll.mouseMoved(with: motion)
        let bar = try #require(scroll.firstSubview(ReactionBar.self))
        #expect(scroll.bounds.contains(bar.frame))
        #expect(!bar.frame.intersects(text))
        let buttons = bar.subviews.compactMap { $0 as? NSButton }
        #expect(buttons.prefix(5).map(\.title) == ["👍", "❤️", "😂", "😮", "😢"])
        let heart = try #require(buttons.first { $0.title == "❤️" })
        let location = NSPoint(x: heart.bounds.midX, y: heart.bounds.midY)
        scroll.updateHover(at: scroll.convert(location, from: heart))
        #expect(scroll.firstSubview(ReactionBar.self) === bar)
        #expect(scroll.hitTest(heart.convert(location, to: scroll.superview)) === heart)
        heart.performClick(nil)
        func heartChip() -> NSButton? {
            let updated = table.view(atColumn: 0, row: row, makeIfNecessary: false)
            return updated?.subviews.compactMap { $0 as? NSButton }.first { !$0.isHidden && $0.title == "❤️" }
        }
        let chip = try await rendered { heartChip() }
        chip.performClick(nil)
        try await rendered { heartChip() == nil ? () : nil }
        let target = try #require(cedar.messages(for: chat).first { $0.messageID == MessageID("m1-r1") })
        #expect(target.reactions.isEmpty)
        #expect(harbor.messages(for: chat) == start)
        scroll.updateHover(at: NSPoint(x: text.midX, y: text.midY))
        let secondBar = try #require(scroll.firstSubview(ReactionBar.self))
        harbor.selectConversation(chat)
        app.selectAccount(harbor.accountID)
        try await rendered { secondBar.superview == nil ? () : nil }
        #expect(scroll.firstSubview(ReactionBar.self) == nil)

        let first = try await rendered { table.view(atColumn: 0, row: 0, makeIfNecessary: false) }
        let body = try #require(first.subviews.compactMap { $0 as? NSTextField }.first { $0.isSelectable })
        scroll.updateHover(at: scroll.convert(NSPoint(x: body.bounds.midX, y: body.bounds.midY), from: body))
        let actions = try #require(scroll.firstSubview(ReactionBar.self))
        let reply = try #require(actions.subviews.compactMap { $0 as? NSButton }.first { $0.toolTip == "Reply in thread" })
        reply.performClick(nil)
        #expect(harbor.draft(for: chat).replyingToMessageID == MessageID("m1"))
        #expect(cedar.draft(for: chat).isEmpty)
    }

    @Test("The reaction bar matches light and dark reference images", arguments: [false, true])
    func appearance(dark: Bool) throws {
        _ = NSApplication.shared
        let bar = ReactionBar(selected: ["👍"], canReply: false) { _ in }
        let window = NSWindow(contentRect: bar.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = NSView(frame: bar.bounds)
        window.contentView?.addSubview(bar)
        bar.layoutSubtreeIfNeeded()
        bar.displayIfNeeded()
        let bitmap = try #require(bar.bitmapImageRepForCachingDisplay(in: bar.bounds))
        bar.cacheDisplay(in: bar.bounds, to: bitmap)
        let name = dark ? "reaction-dark" : "reaction-light"
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "Reference"))
        let reference = try #require(NSBitmapImageRep(data: try Data(contentsOf: url))?.cgImage)
        let actual = try #require(bitmap.cgImage)
        #expect(bar.bounds.size == NSSize(width: 242, height: 36))
        let expected = try pixels(reference)
        let observed = try pixels(actual)
        let difference = zip(expected, observed).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        #expect(Double(difference) / Double(expected.count) < 6, "Unexpected pixels in \(name)")
    }

    // Downsample to tolerate display scale and small differences in system glyph rendering.
    private func pixels(_ image: CGImage) throws -> [UInt8] {
        let context = try #require(CGContext(
            data: nil, width: 121, height: 18, bitsPerComponent: 8, bytesPerRow: 121 * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: 121, height: 18))
        let data = try #require(context.data)
        return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: context.bytesPerRow * context.height))
    }
}
