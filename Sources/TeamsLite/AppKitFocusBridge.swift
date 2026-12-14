import AppKit
import SwiftUI

struct WindowActivityObserver: NSViewRepresentable {
    let onActivityChanged: @MainActor (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onActivityChanged: onActivityChanged)
    }

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onWindowAttached = { window in
            context.coordinator.attach(to: window)
        }
        return view
    }

    func updateNSView(_ nsView: ObserverView, context: Context) {
        context.coordinator.onActivityChanged = onActivityChanged
    }

    final class ObserverView: NSView {
        var onWindowAttached: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowAttached?(window)
        }
    }

    final class Coordinator: NSObject {
        var onActivityChanged: @MainActor (Bool) -> Void
        private weak var observedWindow: NSWindow?

        init(onActivityChanged: @escaping @MainActor (Bool) -> Void) {
            self.onActivityChanged = onActivityChanged
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        @MainActor
        func attach(to window: NSWindow?) {
            guard observedWindow !== window else { return }
            NotificationCenter.default.removeObserver(self)
            observedWindow = window
            guard let window else { return }

            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleDidBecomeKey),
                name: NSWindow.didBecomeKeyNotification,
                object: window
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleDidResignKey),
                name: NSWindow.didResignKeyNotification,
                object: window
            )
            let active = window.isKeyWindow
            Task { @MainActor [onActivityChanged] in
                onActivityChanged(active)
            }
        }

        @objc private func handleDidBecomeKey() {
            Task { @MainActor [onActivityChanged] in
                onActivityChanged(true)
            }
        }

        @objc private func handleDidResignKey() {
            Task { @MainActor [onActivityChanged] in
                onActivityChanged(false)
            }
        }
    }
}
