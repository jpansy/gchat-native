import OSLog
import UserNotifications

/// Shows notifications through the macOS notification center.
@MainActor
final class SystemNotifier: NSObject {
    private let logger = Logger(subsystem: AppInfo.logSubsystem, category: "notifications")
    private let launchLogger = Logger(subsystem: AppInfo.logSubsystem, category: "launch")
    private let center: any NotificationCenterAccess
    private var pendingClick: String?

    /// Whether the chat window has been open since the app started.
    var hasShownWindow: () -> Bool = { true }

    /// Called with the notification's identifier. A click that arrives before
    /// the handler is set is delivered as soon as it is.
    var onClick: ((String) -> Void)? {
        didSet {
            guard let onClick, let identifier = pendingClick else { return }
            pendingClick = nil
            onClick(identifier)
        }
    }

    init(center: any NotificationCenterAccess = MacNotificationCenter()) {
        self.center = center
    }

    func activate() {
        center.setDelegate(self)
    }

    func permission() async -> WebNotificationPermission {
        switch await center.authorizationStatus() {
        case .authorized, .provisional: .granted
        case .denied: .denied
        default: .default
        }
    }

    /// macOS asks the user once. Later calls return the saved answer.
    func requestPermission() async -> WebNotificationPermission {
        do {
            try await center.requestAuthorization()
        } catch {
            logger.error("Permission request failed: \(error.localizedDescription, privacy: .public)")
        }
        return await permission()
    }

    /// Returns whether macOS accepted the notification.
    @discardableResult
    func show(_ notification: ChatNotification) async -> Bool {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        content.sound = notification.isSilent ? nil : .default
        let request = UNNotificationRequest(
            identifier: notification.identifier, content: content, trigger: nil
        )
        do {
            try await center.add(request)
            logger.notice("Notification handed to macOS, silent: \(notification.isSilent, privacy: .public)")
            if !hasShownWindow() {
                launchLogger.notice("Notification handed to macOS before the window was ever shown")
            }
            return true
        } catch {
            logger.error("Notification failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    func remove(identifier: String) {
        center.removeDelivered(identifier: identifier)
    }

    func removeAll() {
        center.removeAllDelivered()
    }

    private static let signedOutIdentifier = "signed-out"

    func showSignedOut() async -> Bool {
        await show(ChatNotification(
            identifier: Self.signedOutIdentifier,
            title: AppInfo.name,
            body: "You’ve been signed out. Sign in to receive messages again."
        ))
    }

    func removeSignedOut() {
        remove(identifier: Self.signedOutIdentifier)
    }

    func sendTestNotification() async {
        guard await requestPermission() == .granted else {
            logger.error("Test notification not sent: permission is missing")
            return
        }
        await show(ChatNotification(
            identifier: "test",
            title: "Test notification",
            body: "Notifications from \(AppInfo.name) are working."
        ))
    }

    func clicked(_ identifier: String) {
        if let onClick {
            onClick(identifier)
        } else {
            pendingClick = identifier
        }
    }
}

extension SystemNotifier: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // Without this, macOS hides notifications while the app is active.
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            let identifier = response.notification.request.identifier
            Task { @MainActor in clicked(identifier) }
        }
        completionHandler()
    }
}
