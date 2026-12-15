import Foundation
import WebKit

enum PageScriptHarnessError: Error {
    case loadTimedOut
    case loadFailed(Error)
}

/// Loads HTML into a WKWebView with the page's own scripts disabled, then runs
/// our script against it, the way the app runs the price script on Skyscanner.
@MainActor
final class PageScriptHarness: NSObject, WKNavigationDelegate {
    private let webView: WKWebView
    private var loadContinuation: CheckedContinuation<Void, Error>?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let preferences = WKWebpagePreferences()
        preferences.allowsContentJavaScript = false
        configuration.defaultWebpagePreferences = preferences
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 800), configuration: configuration)
        super.init()
        webView.navigationDelegate = self
    }

    func load(html: String, baseURL: URL? = nil) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            loadContinuation = continuation
            webView.loadHTMLString(html, baseURL: baseURL)
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                self?.resumeLoad(with: .failure(PageScriptHarnessError.loadTimedOut))
            }
        }
    }

    func evaluate(_ script: String) async throws -> Any? {
        try await webView.evaluateJavaScript(script)
    }

    func evaluate(_ script: String, onHTML html: String) async throws -> Any? {
        try await load(html: html)
        return try await evaluate(script)
    }

    private func resumeLoad(with result: Result<Void, Error>) {
        guard let continuation = loadContinuation else { return }
        loadContinuation = nil
        continuation.resume(with: result)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        resumeLoad(with: .success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        resumeLoad(with: .failure(PageScriptHarnessError.loadFailed(error)))
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        resumeLoad(with: .failure(PageScriptHarnessError.loadFailed(error)))
    }
}
