import AppKit
import SwiftUI

struct WindowActivityObserver: NSViewRepresentable {
    let onActivityChanged: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onActivityChanged = onActivityChanged
        return view
    }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.onActivityChanged = onActivityChanged
    }

    final class ObserverView: NSView {
        var onActivityChanged: (@MainActor (Bool) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
            center.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
            guard let window else { return }
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                center.addObserver(self, selector: #selector(keyStatusChanged(_:)), name: name, object: window)
            }
            reportActivity(window.isKeyWindow)
        }

        @objc private func keyStatusChanged(_ notification: Notification) {
            reportActivity(notification.name == NSWindow.didBecomeKeyNotification)
        }

        private func reportActivity(_ active: Bool) {
            Task { @MainActor [onActivityChanged] in
                onActivityChanged?(active)
            }
        }
    }
}
