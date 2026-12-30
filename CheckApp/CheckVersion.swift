import AppKit
import UserNotifications
import WebKit

/// Runs the app with the simulated page, but with the real notification center, Dock,
/// settings and website data of this Mac. It has its own identity, so all of them are
/// separate from the installed app.
@MainActor
final class CheckVersion {
    private let run: CheckRun
    private let report: FileHandle
    private let chat = SimulatedChat()
    private let notifier = SystemNotifier()
    private var openedAddresses = 0
    private var becameActive = false
    private var windowAppeared = false
    private(set) var delegate: AppDelegate!

    private var window: ChatWindowController { delegate.chatWindow! }
    private var webView: WKWebView { window.webView }
    private var dockLabel: String? { NSApp.dockTile.badgeLabel }
    private var center: UNUserNotificationCenter { .current() }

    init(run: CheckRun, report: FileHandle) {
        // The checks delete all data, so they must never run as the installed app.
        precondition(Bundle.main.bundleIdentifier?.hasSuffix(".check") == true)
        self.run = run
        self.report = report

        let preparation = Task { [chat, run] in
            let store = WKWebsiteDataStore.default()
            switch run {
            case .messages:
                await Self.deleteWebsiteData()
                await chat.storeSession(in: store)
            case .signIn: await Self.deleteWebsiteData()
            case .restart, .offline: break
            }
        }
        if run == .messages || run == .signIn {
            UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
        }
        chat.isOffline = run == .offline

        var edges = run == .signIn ? ChatWindowEdges() : chat.edges
        let load = edges.load
        edges.load = { webView, request in
            Task {
                await preparation.value
                load(webView, request)
            }
        }
        delegate = AppDelegate(
            notifier: notifier,
            makeChatWindow: { [unowned self] in
                ChatWindowController(
                    notifier: $0, startedAtLogin: $1,
                    openExternally: { [unowned self] _ in openedAddresses += 1 },
                    onDockDotChange: $2, edges: edges
                )
            },
            startUpdates: { _ in }
        )
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.becameActive = true } }
        NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.noticeWindow() } }
    }

    private static func deleteWebsiteData() async {
        await WKWebsiteDataStore.default().removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast
        )
    }

    private func noticeWindow() {
        // Checked before the report, too: the event alone could be missed.
        if NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) {
            windowAppeared = true
        }
    }

    func begin() {
        Task {
            _ = await wait { self.delegate.chatWindow != nil }
            switch run {
            case .messages: await checkMessages()
            case .restart: await checkRestart()
            case .offline: await checkOffline()
            case .signIn: await checkSignIn()
            }
            NSApp.terminate(nil)
        }
    }

    // MARK: - Results

    private func record(_ check: Check, _ result: CheckResult, _ reason: String = "") {
        let line = [result.rawValue, check.rawValue, reason].joined(separator: "\t") + "\n"
        try? report.write(contentsOf: Data(line.utf8))
    }

    private func record(_ check: Check, _ passed: Bool, otherwise reason: @autoclosure () -> String) {
        record(check, passed ? .passed : .failed, passed ? "" : reason())
    }

    private func wait(seconds: Double = 15, for condition: () async -> Bool) async -> Bool {
        let end = Date(timeIntervalSinceNow: seconds)
        while Date() < end {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return await condition()
    }

    private func chatOpens(seconds: Double = 15) async -> Bool {
        await wait(seconds: seconds) { self.webView.title == "Chat" && !self.webView.isLoading }
    }

    // MARK: - Checks

    private func checkMessages() async {
        center.removeAllDeliveredNotifications()
        guard await chatOpens() else { return }
        // On the first run macOS asks the user, who needs a moment to answer.
        _ = await wait(seconds: 60) { await self.permission() != .notDetermined }
        let isAllowed = await permission() == .authorized
        await window.refreshNotificationPermission()
        // The page reads the permission when it loads.
        window.loadChat()
        try? await Task.sleep(for: .seconds(1))
        guard await chatOpens() else { return }

        try? await chat.receive(.init(), in: webView)
        record(.dotAppears, await wait { self.dockLabel == "•" }, otherwise: "the Dock icon has no label")
        if isAllowed {
            let isListed = await wait { await self.delivered().contains { $0.title == "Anna" } }
            record(.message, isListed, otherwise: "macOS does not list it")
            // The same action as in the Help menu.
            delegate.sendTestNotification(nil)
            let isTestListed = await wait { await self.delivered().contains { $0.title == "Test notification" } }
            record(.testNotification, isTestListed, otherwise: "macOS does not list it")
        }
        _ = try? await chat.call("read()", in: webView)
        record(.dotDisappears, await wait { self.dockLabel == nil }, otherwise: "the label is still there")

        let before = await delivered().count
        window.confirmSignOut()
        if let button = Self.button("Sign Out", in: window.window?.attachedSheet?.contentView) {
            button.performClick(nil)
            _ = await wait { self.webView.title == "Sign in" }
        }
        if isAllowed, before > 0 {
            let isEmpty = await wait(seconds: 5) { await self.delivered().isEmpty }
            record(.signOut, isEmpty, otherwise: "macOS still lists notifications")
        } else if isAllowed {
            record(.signOut, .notRun, "there was no notification to remove")
        } else {
            // macOS refuses apps in temporary folders without asking.
            let reason = await permission() == .denied
                ? "notifications are turned off for gchat-native Check in System Settings"
                : "nobody has allowed notifications for gchat-native Check yet, or macOS did not ask "
                    + "because the app is in a temporary folder"
            for check in [Check.message, .testNotification, .signOut] { record(check, .notRun, reason) }
        }

        let hasUpdates = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil
        record(
            .noSideEffects, !LoginItem.isEnabled && openedAddresses == 0 && !hasUpdates,
            otherwise: "login item: \(LoginItem.statusText), addresses opened: \(openedAddresses), "
                + "update address: \(hasUpdates)"
        )
        // For the next start. WebKit writes it to the disk with a delay.
        await chat.storeSession(in: .default())
        try? await Task.sleep(for: .seconds(2))
    }

    private func checkRestart() async {
        let isOpen = await chatOpens()
        record(.staysSignedIn, isOpen, otherwise: "the page is “\(webView.title ?? "")”")
        try? await Task.sleep(for: .seconds(2))
        record(.hiddenAtLogin, isHidden, otherwise: hiddenReason)
    }

    private func checkOffline() async {
        center.removeAllDeliveredNotifications()
        guard await wait(for: { self.window.isShowingLoadError }) else {
            record(.quietWithoutNetwork, .failed, "the failed load was not noticed")
            return
        }
        try? await Task.sleep(for: .seconds(2))
        let notifications = await delivered().count
        record(
            .quietWithoutNetwork, isHidden && notifications == 0 && dockLabel == nil,
            otherwise: "\(hiddenReason), notifications: \(notifications), Dock label: \(dockLabel ?? "none")"
        )
        chat.isOffline = false
        let isOpen = await chatOpens(seconds: 40)
        record(
            .loadsLater, isOpen && isHidden,
            otherwise: "page: “\(webView.title ?? "")”, \(hiddenReason)"
        )
    }

    /// Opens the real page and looks at it. Nothing is typed or clicked.
    private func checkSignIn() async {
        let isOpen = await wait(seconds: 40) {
            guard !self.window.isShowingLoadError else { return true }
            guard GoogleHosts.isSignIn(self.webView.url) else { return false }
            // The field for the address, as seen in December 2026.
            let field = "document.querySelector('input[autocomplete~=username]')?.offsetWidth > 0"
            return (try? await self.webView.evaluateJavaScript(field)) as? Bool == true
        }
        if window.isShowingLoadError {
            record(.signInPage, .notRun, "Google could not be reached")
        } else {
            record(
                .signInPage, isOpen && window.window?.isVisible == true,
                otherwise: "the page is at \(webView.url?.host() ?? "no address"), "
                    + "window visible: \(window.window?.isVisible == true)"
            )
        }
        await Self.deleteWebsiteData()
    }

    private func permission() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    private func delivered() async -> [UNNotificationContent] {
        await center.deliveredNotifications().map(\.request.content)
    }

    private var isHidden: Bool {
        noticeWindow()
        return !windowAppeared && !becameActive && !NSApp.isActive && !window.hasBeenShown
    }

    private var hiddenReason: String { "window opened: \(windowAppeared), came to the front: \(becameActive)" }

    private static func button(_ title: String, in view: NSView?) -> NSButton? {
        guard let view else { return nil }
        if let button = view as? NSButton, button.title == title { return button }
        return view.subviews.lazy.compactMap { Self.button(title, in: $0) }.first
    }
}
