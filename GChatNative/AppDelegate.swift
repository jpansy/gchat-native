import AppKit
import OSLog

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let logger = Logger(subsystem: AppInfo.logSubsystem, category: "launch")
    private let notifier = SystemNotifier()
    private let updater = Updater()
    private var chatWindow: ChatWindowController?
    private var backgroundActivity: (any NSObjectProtocol)?
    private var earlyLaunchEvent: LaunchEvent?

    private var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make(target: self, updateItem: updater.makeMenuItem())
        guard !isRunningTests else { return }
        earlyLaunchEvent = .current
        log(earlyLaunchEvent, at: "will finish launching")
        // Must be set before launch finishes, so that a click on a notification
        // that starts the app is delivered.
        notifier.activate()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !isRunningTests else { return }
        let launchEvent = LaunchEvent.current
        log(launchEvent, at: "did finish launching")
        let isLoginStart = LaunchEvent.isLoginStart([earlyLaunchEvent, launchEvent])

        // App Nap would delay messages while the window is closed.
        backgroundActivity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "Receiving chat messages"
        )

        let chatWindow = ChatWindowController(
            notifier: notifier,
            startedAtLogin: isLoginStart,
            onDockDotChange: { NSApp.dockTile.badgeLabel = $0 ? "•" : nil }
        )
        self.chatWindow = chatWindow
        notifier.hasShownWindow = { [weak chatWindow] in chatWindow?.hasBeenShown ?? true }
        notifier.onClick = { [weak chatWindow] identifier in
            chatWindow?.show()
            chatWindow?.notificationClicked(identifier)
        }
        // At login, only load the page, so that notifications arrive.
        if !isLoginStart { chatWindow.show() }
        logger.notice("""
            Start at login: \(isLoginStart, privacy: .public), \
            login item: \(LoginItem.statusText, privacy: .public), \
            window shown: \(chatWindow.hasBeenShown, privacy: .public), \
            in Applications folder: \(Self.isInApplicationsFolder, privacy: .public)
            """)
        if isLoginStart {
            // It can open windows of its own, so it waits until the user is there.
            chatWindow.onFirstShow = { [updater] in updater.start() }
        } else {
            updater.start()
        }
        chatWindow.startSessionChecks()

        Task {
            // Read the permission first, so that the page sees the right value.
            await chatWindow.refreshNotificationPermission()
            chatWindow.loadChat()
            _ = await notifier.requestPermission()
            await chatWindow.refreshNotificationPermission()
        }
    }

    /// Another copy of the app could be the one that macOS opens at login.
    private static var isInApplicationsFolder: Bool {
        Bundle.main.bundleURL.deletingLastPathComponent().path == "/Applications"
    }

    private func log(_ event: LaunchEvent?, at point: String) {
        logger.notice("""
            Event at \(point, privacy: .public): \
            \(event?.description ?? "none", privacy: .public)
            """)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if chatWindow?.hasBeenShown == false {
            logger.notice("App became active before its window was ever shown")
        }
        // The user may have changed the permission in System Settings.
        Task { await chatWindow?.refreshNotificationPermission() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        chatWindow?.show()
        return false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    // MARK: - Menu actions

    @objc func showAbout(_ sender: Any?) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let credits = NSAttributedString(
            string: "\(AppInfo.subtitle)\n\n\(AppInfo.disclaimer)",
            attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: paragraph,
            ]
        )
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: AppInfo.name,
            .credits: credits,
        ])
    }

    @objc func toggleOpenAtLogin(_ sender: Any?) {
        LoginItem.toggle()
    }

    @objc func showChatWindow(_ sender: Any?) {
        chatWindow?.show()
    }

    @objc func reloadChat(_ sender: Any?) {
        chatWindow?.reload()
    }

    @objc func sendToThings(_ sender: Any?) {
        Task { await chatWindow?.sendToThings() }
    }

    @objc func signOut(_ sender: Any?) {
        chatWindow?.confirmSignOut()
    }

    @objc func sendTestNotification(_ sender: Any?) {
        Task { await notifier.sendTestNotification() }
    }
}

extension AppDelegate: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(toggleOpenAtLogin):
            // macOS calls this each time the menu opens.
            menuItem.state = LoginItem.isEnabled ? .on : .off
            return true
        case #selector(sendToThings):
            return chatWindow?.window?.isKeyWindow == true && chatWindow?.canSendToThings == true
        default:
            return true
        }
    }
}
