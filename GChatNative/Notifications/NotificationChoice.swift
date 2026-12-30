import Foundation

/// What the user wants to be notified about. macOS has only one setting for the whole app.
enum NotificationChoice: String, CaseIterable {
    case allMessages
    /// Only what the app itself reports, such as a lost session.
    case importantOnly

    private static let key = "NotifyAbout"

    var title: String {
        switch self {
        case .allMessages: "All Messages"
        case .importantOnly: "Important Notices Only"
        }
    }

    static func current(in defaults: UserDefaults) -> NotificationChoice {
        defaults.string(forKey: key).flatMap(NotificationChoice.init) ?? .allMessages
    }

    func save(in defaults: UserDefaults) {
        defaults.set(rawValue, forKey: Self.key)
    }
}
