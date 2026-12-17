import AppKit
import Foundation
import WebKit
import TeamsLiteCore

/// Hosts the Microsoft desktop sign-in page and captures its HTTPS native-client
/// redirect before WebKit attempts to load it. ASWebAuthenticationSession only
/// supports custom-scheme callbacks, so it cannot host this Teams redirect.
@MainActor
final class NativeClientAuthPresenter: NSObject, WKNavigationDelegate, NSWindowDelegate {
    private static var activePresenter: NativeClientAuthPresenter?

    private let redirectURL: URL
    private var window: NSWindow?
    private var continuation: CheckedContinuation<URL, Error>?

    init(redirectURL: URL) {
        self.redirectURL = redirectURL
    }

    func authenticate(url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            Self.activePresenter = self

            let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 720))
            webView.customUserAgent = EntraOAuthConfiguration.microsoftTeamsUserAgent
            webView.navigationDelegate = self
            webView.allowsBackForwardNavigationGestures = true
            webView.allowsMagnification = true

            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 720),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "Sign in"
            window.contentView = webView
            window.delegate = self
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
            window.makeKeyAndOrderFront(nil)
            NSApplication.shared.activate(ignoringOtherApps: true)
            webView.load(URLRequest(url: url))
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url, matchesRedirect(url) else {
            decisionHandler(.allow)
            return
        }
        decisionHandler(.cancel)
        finish(.success(url))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code == NSURLErrorCancelled { return }
        finish(.failure(error))
    }

    func windowWillClose(_ notification: Notification) {
        finish(.failure(CancellationError()))
    }

    private func matchesRedirect(_ url: URL) -> Bool {
        guard let candidate = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let expected = URLComponents(url: redirectURL, resolvingAgainstBaseURL: false)
        else { return false }
        return candidate.scheme?.lowercased() == expected.scheme?.lowercased()
            && candidate.host?.lowercased() == expected.host?.lowercased()
            && candidate.port == expected.port
            && candidate.path == expected.path
    }

    private func finish(_ result: Result<URL, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        window?.delegate = nil
        window?.close()
        window = nil
        Self.activePresenter = nil
        switch result {
        case .success(let url): continuation.resume(returning: url)
        case .failure(let error): continuation.resume(throwing: error)
        }
    }
}
