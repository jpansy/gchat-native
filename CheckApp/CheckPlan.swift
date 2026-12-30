/// What is checked on a Mac, one start of the check version after the other.
///
/// The command and the check version share this list. So a check without a result is
/// noticed even if the check version crashes or stops.
enum CheckRun: String, CaseIterable {
    case messages, restart, offline, signIn

    /// Starts the way macOS does it after a login.
    var startsAtLogin: Bool { self == .restart || self == .offline }

    var checks: [Check] {
        switch self {
        case .messages: [.dotAppears, .dotDisappears, .message, .testNotification, .signOut, .noSideEffects]
        case .restart: [.staysSignedIn, .hiddenAtLogin]
        case .offline: [.quietWithoutNetwork, .loadsLater]
        case .signIn: [.signInPage]
        }
    }
}

enum Check: String {
    case dotAppears = "A message puts a dot on the Dock icon"
    case dotDisappears = "Reading it removes the dot"
    case message = "macOS lists the notification of a message"
    case testNotification = "macOS lists the test notification"
    case signOut = "Signing out removes the notifications"
    case noSideEffects = "Nothing outside the check version is touched"
    case staysSignedIn = "The sign-in survives a restart"
    case hiddenAtLogin = "A start at login opens no window and leaves the front app alone"
    case quietWithoutNetwork = "A start at login without a network stays quiet"
    case loadsLater = "The page loads by itself once the network is back"
    case signInPage = "Google's real sign-in page opens"
}

enum CheckResult: String {
    case passed, failed, notRun = "not run"
}
