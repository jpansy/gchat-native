import UserNotifications

/// The part of the macOS notification center that the app uses. Tests replace it.
@MainActor
protocol NotificationCenterAccess {
    func setDelegate(_ delegate: any UNUserNotificationCenterDelegate)
    func authorizationStatus() async -> UNAuthorizationStatus
    func requestAuthorization() async throws
    func add(_ request: sending UNNotificationRequest) async throws
    func removeDelivered(identifier: String)
    func removeAllDelivered()
}

struct MacNotificationCenter: NotificationCenterAccess {
    func setDelegate(_ delegate: any UNUserNotificationCenterDelegate) {
        UNUserNotificationCenter.current().delegate = delegate
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    func requestAuthorization() async throws {
        _ = try await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge])
    }

    func add(_ request: sending UNNotificationRequest) async throws {
        try await UNUserNotificationCenter.current().add(request)
    }

    func removeDelivered(identifier: String) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [identifier])
    }

    func removeAllDelivered() {
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }
}
