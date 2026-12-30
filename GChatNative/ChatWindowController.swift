import AppKit
import OSLog
import WebKit

/// Owns the chat window. Closing the window only hides it: the page keeps
/// running, so that notifications still arrive.
@MainActor
final class ChatWindowController: NSWindowController {
    private static let logger = Logger(subsystem: AppInfo.logSubsystem, category: "web")
    private static let launchLogger = Logger(subsystem: AppInfo.logSubsystem, category: "launch")

    let webView: ChatWebView
    private let openExternally: (URL) -> Void
    private let bridge: NotificationBridge
    let pageIcon: PageIconMonitor
    private let pageColor = PageColorMonitor()
    /// The color at the top edge of the page, or nil if it is not known.
    private var topColor: NSColor? { didSet { updateTitleBar() } }
    private var isFullScreen = false { didSet { updateTitleBar() } }
    private var buttonAppearance: NSKeyValueObservation?
    private let selection = TextSelection()
    private var session: SessionMonitor?
    private let notifier: SystemNotifier
    private let onDockDotChange: (Bool) -> Void
    private var unreadState = UnreadState.unknown { didSet { updateDockDot() } }
    private var isSignedOut = false { didSet { updateDockDot() } }
    private let isThingsInstalled: () -> Bool
    private var signInRedirect = SignInRedirect()
    private let hintBar = HintBar()
    private let hintPolicy: NotificationHintPolicy
    private let edges: ChatWindowEdges
    let usage: UsageCounts
    /// Nil while the window is open, also when it is minimized.
    private var closedSince: Date?
    /// Stays false after a start at login until the user opens the window.
    private(set) var hasBeenShown = false
    var onFirstShow: () -> Void = {}

    private static let wasOpenKey = "GoogleChatWasOpen"
    private let startedAtLogin: Bool
    private let defaults: UserDefaults

    var chatURL = GoogleHosts.chatURL
    /// Together at most 30 seconds, the longest time between two attempts.
    var retryInterval = Duration.seconds(10)
    var retryTimeout: TimeInterval = 20
    private var errorNavigation: WKNavigation?
    /// Runs while the window shows the error page.
    private var retryTask: Task<Void, Never>?
    var isShowingLoadError: Bool { retryTask != nil }

    init(
        notifier: SystemNotifier,
        startedAtLogin: Bool = false,
        dataStore: WKWebsiteDataStore = .default(),
        defaults: UserDefaults = .standard,
        openExternally: @escaping (URL) -> Void = {
            if !NSWorkspace.shared.open($0) {
                logger.error("No app could open an address")
            }
        },
        onDockDotChange: @escaping (Bool) -> Void = { _ in },
        isThingsInstalled: @escaping () -> Bool = {
            NSWorkspace.shared.urlForApplication(toOpen: URL(string: "things:///")!) != nil
        },
        edges: ChatWindowEdges = .init()
    ) {
        self.edges = edges
        usage = UsageCounts(defaults: defaults, now: edges.now)
        closedSince = edges.now()
        hintPolicy = NotificationHintPolicy(defaults: defaults)
        self.startedAtLogin = startedAtLogin
        self.defaults = defaults
        self.isThingsInstalled = isThingsInstalled
        self.notifier = notifier
        self.onDockDotChange = onDockDotChange
        self.openExternally = openExternally
        let configuration = Self.makeConfiguration()
        configuration.websiteDataStore = dataStore
        bridge = NotificationBridge(
            notifier: notifier,
            otherScripts: [
                PageIconMonitor.userScript, PageColorMonitor.userScript, TextSelection.userScript,
                SentMessage.userScript,
            ]
        )
        bridge.install(in: configuration.userContentController)
        pageIcon = PageIconMonitor()
        pageIcon.install(in: configuration.userContentController)
        pageColor.install(in: configuration.userContentController)
        selection.install(in: configuration.userContentController)
        webView = ChatWebView(frame: .zero, configuration: configuration)
        #if DEBUG
        webView.isInspectable = true
        #endif

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        // macOS still uses the title, for example in the Window menu and for VoiceOver.
        window.title = AppInfo.name
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.contentMinSize = NSSize(width: 480, height: 400)
        window.isReleasedWhenClosed = false
        hintBar.isHidden = true
        window.contentView = Self.makeContentView(hintBar: hintBar, webView: webView)
        window.center()
        window.setFrameAutosaveName("ChatWindow")

        super.init(window: window)
        window.delegate = self
        webView.navigationDelegate = self
        webView.uiDelegate = self
        pageIcon.onChange = { [weak self] state in
            self?.unreadState = state
            self?.session?.iconChanged(to: state)
        }
        pageColor.onChange = { [weak self] in self?.topColor = $0 }
        updateTitleBar()
        addClickArea(to: window)
        // macOS removes the appearance of the title bar shortly after leaving full screen.
        buttonAppearance = window.standardWindowButton(.closeButton)?.observe(\.effectiveAppearance) {
            [weak self] _, _ in
            Task { @MainActor in self?.updateTitleBar() }
        }
        pageIcon.onUnknownIcon = { [usage] in usage.add(.unknownIcon) }
        bridge.showsMessages = { NotificationChoice.current(in: defaults) == .allMessages }
        bridge.onShown = { [weak self] in
            guard let self else { return }
            usage.addMessage(windowClosedSince: closedSince)
        }
        session = makeSessionMonitor()
        webView.onSendToThings = { [weak self] in
            Task { await self?.sendToThings() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private static func makeContentView(hintBar: NSView, webView: NSView) -> NSView {
        let stack = NSStackView(views: [hintBar, webView])
        stack.orientation = .vertical
        stack.spacing = 0
        stack.distribution = .fill
        webView.setContentHuggingPriority(.init(1), for: .vertical)
        NSLayoutConstraint.activate([
            hintBar.widthAnchor.constraint(equalTo: stack.widthAnchor),
            webView.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        return stack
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

    /// The background of the window shows through the title bar and has the color of the page.
    /// The page itself stays below the title bar, so that the buttons cover nothing.
    ///
    /// In full screen macOS shows the title bar above the page. A normal one covers it.
    private func updateTitleBar() {
        guard let window else { return }
        window.backgroundColor = topColor ?? .windowBackgroundColor
        window.titlebarAppearsTransparent = !isFullScreen
        // The buttons have to stand out from the page, whatever macOS uses. Only their own view
        // changes: the page would take a change of the whole window as one of the system setting.
        let titleBar = window.standardWindowButton(.closeButton)?.superview
        let appearance = isFullScreen ? nil : topColor.flatMap(Self.appearance)
        // Setting the same one again would be reported as a change, without an end.
        if titleBar?.appearance?.name != appearance?.name {
            titleBar?.appearance = appearance
        }
    }

    /// A transparent title bar does not get clicks beside its buttons, so a double-click would do
    /// nothing. An empty view takes them, and the title bar then does what macOS is set to.
    private func addClickArea(to window: NSWindow) {
        guard let titleBar = window.standardWindowButton(.closeButton)?.superview else { return }
        let area = NSView(frame: titleBar.bounds)
        area.autoresizingMask = [.width, .height]
        titleBar.addSubview(area, positioned: .below, relativeTo: nil)
    }

    private static func appearance(for color: NSColor) -> NSAppearance? {
        guard let color = color.usingColorSpace(.sRGB) else { return nil }
        let brightness = 0.299 * color.redComponent + 0.587 * color.greenComponent + 0.114 * color.blueComponent
        return NSAppearance(named: brightness < 0.5 ? .darkAqua : .aqua)
    }

    func show() {
        let isFirstTime = !hasBeenShown
        hasBeenShown = true
        closedSince = nil
        NSApp.activate()
        if window?.isMiniaturized == true {
            window?.deminiaturize(nil)
        }
        window?.makeKeyAndOrderFront(nil)
        if isFirstTime {
            Self.launchLogger.notice("Window shown for the first time")
            onFirstShow()
        }
    }

    /// Waits a little, because macOS can open the window after the start. A user who opens
    /// it that quickly counts as well.
    func countLoginStart() {
        Task { [weak self, edges] in
            guard (try? await edges.sleep(.seconds(5))) != nil, let self else { return }
            usage.add(window?.isVisible == true ? .loginStartWithWindow : .loginStartHidden)
        }
    }

    func loadChat() {
        signInRedirect.reset()
        var request = URLRequest(url: chatURL)
        if isShowingLoadError { request.timeoutInterval = retryTimeout }
        edges.load(webView, request)
    }

    func reload() {
        // After a failed load there is no usable page to reload.
        if !isShowingLoadError, webView.url?.scheme == "https" {
            edges.reload(webView)
        } else {
            loadChat()
        }
    }

    func refreshNotificationPermission() async {
        await bridge.refreshPermission(in: webView.configuration.userContentController)
        hintPolicy.permissionChanged(to: bridge.permission)
        updateHint()
    }

    private func updateHint() {
        let hint = hintPolicy.hint(
            permission: bridge.permission,
            isGoogleChatLoaded: webView.url?.host() == GoogleHosts.chatURL.host()
        )
        guard let hint else {
            hintBar.isHidden = true
            return
        }
        let opensSettings = hint == .systemPermission
        hintBar.configure(
            text: hint.text,
            actionTitle: opensSettings ? "Open Notification Settings" : nil,
            onAction: opensSettings ? { NSWorkspace.shared.open(Self.notificationSettingsURL) } : nil,
            onDismiss: { [weak self] in
                self?.hintPolicy.dismiss(hint)
                self?.updateHint()
            }
        )
        hintBar.isHidden = false
    }

    private static let notificationSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
            + "?id=\(Bundle.main.bundleIdentifier ?? "")"
    )!

    func notificationClicked(_ identifier: String) {
        bridge.dispatchClick(identifier, in: webView)
    }

    /// Starts to check regularly whether Google has ended the session.
    func startSessionChecks() {
        session?.start()
    }

    private func makeSessionMonitor() -> SessionMonitor {
        let wasOpen = startedAtLogin && defaults.bool(forKey: Self.wasOpenKey)
        return SessionMonitor(wasOpen: wasOpen, actions: .init(
            check: { [weak self, edges, usage] in
                guard let store = self?.webView.configuration.websiteDataStore.httpCookieStore else {
                    return .init(result: .unclear, detail: "window closed")
                }
                let outcome = await edges.checkSignIn(await store.allCookies(), SafariUserAgent.full)
                switch outcome.result {
                case .signedIn: usage.add(.checkSignedIn)
                case .signedOut: usage.add(.checkSignedOut)
                case .unclear: usage.add(.checkUnclear)
                }
                return outcome
            },
            hasAlert: { [weak self] in
                guard let webView = self?.webView else { return false }
                return await PageAlert.isShown(in: webView)
            },
            isUserLooking: { [weak self] in self?.isUserLooking ?? false },
            reload: { [weak self] in self?.reload() },
            showSignedOut: { [weak self] in
                self?.isSignedOut = true
                Task {
                    guard let self, await self.notifier.showSignedOut() else { return }
                    self.usage.add(.signedOutNotice)
                }
            },
            clearSignedOut: { [weak self] in
                self?.isSignedOut = false
                self?.notifier.removeSignedOut()
            },
            rememberOpen: { [defaults] in defaults.set($0, forKey: Self.wasOpenKey) },
            sleep: { [edges] in try await edges.sleep($0) }
        ))
    }

    private func updateDockDot() {
        onDockDotChange(unreadState == .unread || isSignedOut)
    }

    /// Whether the window is visible and focused.
    var isUserLooking: Bool { window.map(edges.isUserLooking) ?? false }

    var canSendToThings: Bool { selection.exists }

    func sendToThings() async {
        guard let selection = await selection.read(in: webView) else { return }
        guard isThingsInstalled() else {
            Self.logger.error("Nothing sent to Things: no app opens its addresses")
            return
        }
        openExternally(ThingsToDo(selection: selection, page: webView.url).url)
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
        session?.userSignedOut()
        stopRetrying()
        // Leave the page first, so that it cannot store or show anything anymore.
        webView.loadHTMLString("", baseURL: nil)
        bridge.removeAllNotifications()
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
        // The error page is still there. Loading it again would only make it flicker.
        guard !isShowingLoadError else { return }
        Self.logger.error("Loading failed: \(error.domain, privacy: .public) \(error.code)")
        startRetrying()
        errorNavigation = webView.loadHTMLString(
            """
            <!DOCTYPE html><html lang="en"><meta charset="utf-8">
            <meta name="color-scheme" content="light dark">
            <style>html { background: Canvas; }</style>
            <body style="font: 15px -apple-system; text-align: center; padding-top: 30vh">
            <p><strong>Google Chat could not be loaded.</strong></p>
            <p>Check your internet connection. The app keeps trying, or press ⌘R to try now.</p>
            """,
            baseURL: nil
        )
    }

    private func startRetrying() {
        retryTask = Task { [weak self, retryInterval] in
            while (try? await Task.sleep(for: retryInterval)) != nil, let self {
                // Leave an attempt that is still running alone, such as one after ⌘R.
                if !webView.isLoading { loadChat() }
            }
        }
    }

    private func stopRetrying() {
        retryTask?.cancel()
        retryTask = nil
        errorNavigation = nil
    }
}

extension ChatWindowController: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        closedSince = edges.now()
    }

    func windowWillEnterFullScreen(_ notification: Notification) { isFullScreen = true }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { isFullScreen = false }
    func windowDidExitFullScreen(_ notification: Notification) { isFullScreen = false }
}

extension ChatWindowController: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        // Requests for a new window continue in the UI delegate.
        guard let frame = navigationAction.targetFrame, let url = navigationAction.request.url
        else { return .allow }

        if frame.isMainFrame, signInRedirect.shouldRedirect(from: url) {
            edges.load(webView, URLRequest(url: GoogleHosts.signInURL))
            return .cancel
        }
        // Pages load their own content without a click.
        guard navigationAction.navigationType == .linkActivated else { return .allow }
        if !frame.isMainFrame, url.host() != nil, url.host() == frame.request.url?.host() {
            return .allow
        }

        let decision = LinkPolicy.decision(for: url, from: webView.url, isNewWindow: false)
        if decision == .app(url) { return .allow }
        open(url, decision)
        return .cancel
    }

    private func open(_ url: URL, _ decision: LinkPolicy.Decision) {
        switch decision {
        case .app(let address): edges.load(webView, URLRequest(url: address))
        case .external: openExternally(url)
        case .ignore: Self.logger.notice("Ignored a link of an unsupported type")
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if isShowingLoadError, navigation !== errorNavigation {
            Self.logger.notice("A page loaded after a failed attempt")
            stopRetrying()
        }
        // Google Chat reports its state again once it has loaded.
        pageIcon.reset()
        let url = webView.url
        session?.pageChanged(
            to: GoogleHosts.isChat(url) ? .chat : GoogleHosts.isSignIn(url) ? .signIn : .other
        )
        selection.reset()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        signInRedirect.didLoad(webView.url)
        updateHint()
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
        // The error page is gone too, so it has to be shown again if this fails.
        stopRetrying()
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
        // The app has only one window.
        if let url = navigationAction.request.url {
            open(url, LinkPolicy.decision(for: url, from: webView.url, isNewWindow: true))
        }
        return nil
    }
}
