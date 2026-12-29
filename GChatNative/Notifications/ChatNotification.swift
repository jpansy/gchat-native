import Foundation

/// A message from the page script to the app.
enum NotificationMessage: Equatable {
    case requestPermission
    case show(ChatNotification)
    case close(identifier: String)
    /// The page used one of the notification APIs for the first time.
    case used(NotificationAPI)

    init?(body: Any) {
        guard let body = body as? [String: Any], let type = body["type"] as? String else {
            return nil
        }
        switch type {
        case "requestPermission":
            self = .requestPermission
        case "show":
            guard let notification = ChatNotification(body: body) else { return nil }
            self = .show(notification)
        case "close":
            guard let identifier = body["identifier"] as? String else { return nil }
            self = .close(identifier: identifier)
        case "used":
            guard let api = (body["api"] as? String).flatMap(NotificationAPI.init) else { return nil }
            self = .used(api)
        default:
            return nil
        }
    }
}

enum NotificationAPI: String {
    case permission, requestPermission
    case permissionsQuery = "permissions.query"
    case notification = "Notification"
    case showNotification
    case serviceWorkerReady = "serviceWorker.ready"
}

struct ChatNotification: Equatable {
    /// Two notifications with the same identifier replace each other.
    var identifier: String
    var title: String
    var body: String
    var isSilent: Bool

    init(identifier: String, title: String, body: String, isSilent: Bool = false) {
        self.identifier = identifier
        self.title = title
        self.body = body
        self.isSilent = isSilent
    }

    init?(body: [String: Any]) {
        guard let identifier = body["identifier"] as? String, !identifier.isEmpty,
              let title = body["title"] as? String
        else { return nil }
        self.init(
            identifier: identifier,
            title: title,
            body: body["body"] as? String ?? "",
            isSilent: body["silent"] as? Bool ?? false
        )
    }
}

/// The permission values defined by the web Notification API.
enum WebNotificationPermission: String {
    case `default`, granted, denied
}
