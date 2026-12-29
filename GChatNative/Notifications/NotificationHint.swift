import Foundation

/// A message in the chat window that helps the user to receive notifications.
enum NotificationHint: String {
    /// macOS does not allow the app to show notifications.
    case systemPermission
    /// Google Chat has its own setting, which the app cannot read.
    case googleChatSetting

    var text: String {
        switch self {
        case .systemPermission:
            "macOS does not allow \(AppInfo.name) to show notifications."
        case .googleChatSetting:
            "To be notified about messages, click Settings at the top right of Google Chat "
                + "and turn on “Allow chat notifications”."
        }
    }
}

/// Decides which hint to show and remembers which ones the user has dismissed.
struct NotificationHintPolicy {
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func hint(
        permission: WebNotificationPermission, isGoogleChatLoaded: Bool
    ) -> NotificationHint? {
        if permission == .denied, !isDismissed(.systemPermission) {
            return .systemPermission
        }
        // Google Chat's setting has no effect until macOS allows notifications.
        if permission == .granted, isGoogleChatLoaded, !isDismissed(.googleChatSetting) {
            return .googleChatSetting
        }
        return nil
    }

    func dismiss(_ hint: NotificationHint) {
        defaults.set(true, forKey: key(for: hint))
    }

    /// Once the permission has been granted, losing it again is worth a new hint.
    func permissionChanged(to permission: WebNotificationPermission) {
        if permission == .granted {
            defaults.removeObject(forKey: key(for: .systemPermission))
        }
    }

    private func isDismissed(_ hint: NotificationHint) -> Bool {
        defaults.bool(forKey: key(for: hint))
    }

    private func key(for hint: NotificationHint) -> String {
        "dismissedHint.\(hint.rawValue)"
    }
}
