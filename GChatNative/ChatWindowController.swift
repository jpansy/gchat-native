import AppKit
import OSLog
import WebKit

/// Owns the chat window. Closing the window only hides it: the page keeps
/// running, so that notifications still arrive.
@MainActor
final class ChatWindowController: NSWindowController {
    private static let logger = Logger(subsystem: AppInfo.logSubsystem, category: "web")

    private let webView: WKWebView
    private let bridge: NotificationBridge
    /// Prevents a loop for accounts that are signed in but cannot use Google Chat.
    private var hasRedirectedToSignIn = false

    init(notifier: SystemNotifier) {
        let configuration = Self.makeConfiguration()
        bridge = NotificationBridge(notifier: notifier)
        bridge.install(in: configuration.userContentController)
        webView = WKWebView(frame: .zero, configuration: configuration)
        #if DEBUG
        webView.isInspectable = true
        #endif

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = AppInfo.name
        window.contentMinSize = NSSize(width: 480, height: 400)
        window.isReleasedWhenClosed = false
        window.contentView = webView
        window.center()
        window.setFrameAutosaveName("ChatWindow")

        super.init(window: window)
        webView.navigationDelegate = self
        webView.uiDelegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    static func makeConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        // The default store is persistent and keeps the user signed in.
        configuration.websiteDataStore = .default()
        configuration.applicationNameForUserAgent = SafariUserAgent.applicationName
        // Keep the page running at full speed while the window is closed.
        configuration.preferences.inactiveSchedulingPolicy = .none
        // Google Chat plays its own sound and marks its notifications as silent.
        configuration.mediaTypesRequiringUserActionForPlayback = []
        return configuration
    }

    func show() {
        NSApp.activate()
        if window?.isMiniaturized == true {
            window?.deminiaturize(nil)
        }
        window?.makeKeyAndOrderFront(nil)
    }

    func loadChat() {
        hasRedirectedToSignIn = false
        webView.load(URLRequest(url: GoogleHosts.chatURL))
    }

    func reload() {
        // After a failed load there is no usable page to reload.
        if webView.url?.scheme == "https" {
            webView.reload()
        } else {
            loadChat()
        }
    }

    func refreshNotificationPermission() async {
        await bridge.refreshPermission(in: webView.configuration.userContentController)
    }

    func notificationClicked(_ identifier: String) {
        bridge.dispatchClick(identifier, in: webView)
    }

    func confirmSignOut() {
        guard let window else { return }
        show()
        let alert = NSAlert()
        alert.messageText = "Sign out of Google Chat?"
        alert.informativeText = """
            This removes all website data stored by \(AppInfo.name), including your \
            sign-in. Your messages are not deleted.
            """
        alert.addButton(withTitle: "Sign Out")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            Task { await self?.signOut() }
        }
    }

    private func signOut() async {
        await webView.configuration.websiteDataStore.removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
            modifiedSince: .distantPast
        )
        loadChat()
    }

    private func showLoadError(_ error: any Error) {
        let error = error as NSError
        // A redirect or a new navigation cancels the previous one.
        if error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled { return }
        if error.domain == "WebKitErrorDomain", error.code == 102 { return }
        Self.logger.error("Loading failed: \(error.domain, privacy: .public) \(error.code)")
        webView.loadHTMLString(
            """
            <!DOCTYPE html><html lang="en"><meta charset="utf-8">
            <meta name="color-scheme" content="light dark">
            <body style="font: 15px -apple-system; text-align: center; padding-top: 30vh">
            <p><strong>Google Chat could not be loaded.</strong></p>
            <p>Check your internet connection, then press ⌘R to try again.</p>
            """,
            baseURL: nil
        )
    }
}

extension ChatWindowController: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        guard navigationAction.targetFrame?.isMainFrame == true,
              let url = navigationAction.request.url,
              GoogleHosts.isProductPage(url),
              !hasRedirectedToSignIn
        else { return .allow }
        hasRedirectedToSignIn = true
        webView.load(URLRequest(url: GoogleHosts.signInURL))
        return .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Google Chat loaded, so a later redirect means that the user signed out.
        if webView.url?.host() == GoogleHosts.chatURL.host() {
            hasRedirectedToSignIn = false
        }
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: any Error
    ) {
        showLoadError(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Self.logger.error("Web content process ended; reloading")
        reload()
    }
}

extension ChatWindowController: WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // Sign-in continues in the main window. Other new windows are not
        // supported yet.
        if let url = navigationAction.request.url, GoogleHosts.isSignIn(url) {
            webView.load(navigationAction.request)
        } else {
            Self.logger.info("Ignored a request to open a new window")
        }
        return nil
    }
}
