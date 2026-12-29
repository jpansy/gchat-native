import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let notifier = SystemNotifier()
    private let updater = Updater()
    private var chatWindow: ChatWindowController?
    private var backgroundActivity: (any NSObjectProtocol)?

    private var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make(target: self, updateItem: updater.makeMenuItem())
        guard !isRunningTests else { return }
        // Must be set before launch finishes, so that a click on a notification
        // that starts the app is delivered.
        notifier.activate()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !isRunningTests else { return }

        // App Nap would delay messages while the window is closed.
        backgroundActivity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "Receiving chat messages"
        )

        let chatWindow = ChatWindowController(
            notifier: notifier,
            onDockDotChange: { NSApp.dockTile.badgeLabel = $0 ? "•" : nil }
        )
        self.chatWindow = chatWindow
        notifier.onClick = { [weak chatWindow] identifier in
            chatWindow?.show()
            chatWindow?.notificationClicked(identifier)
        }
        chatWindow.show()
        updater.start()
        chatWindow.startSessionChecks()

        Task {
            // Read the permission first, so that the page sees the right value.
            await chatWindow.refreshNotificationPermission()
            chatWindow.loadChat()
            _ = await notifier.requestPermission()
            await chatWindow.refreshNotificationPermission()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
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
        guard menuItem.action == #selector(sendToThings) else { return true }
        return chatWindow?.window?.isKeyWindow == true && chatWindow?.canSendToThings == true
    }
}
