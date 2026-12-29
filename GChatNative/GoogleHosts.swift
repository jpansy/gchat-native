import Foundation

enum GoogleHosts {
    static let chatURL = URL(string: "https://chat.google.com/")!

    /// Asks for a sign-in if there is none, then continues to Google Chat.
    static let signInURL = URL(
        string: "https://accounts.google.com/ServiceLogin?continue=https://chat.google.com/"
    )!

    /// Hosts that serve Google Chat and may show notifications.
    static let chat: Set<String> = ["chat.google.com", "mail.google.com"]

    static func mayNotify(scheme: String, host: String) -> Bool {
        scheme == "https" && chat.contains(host)
    }

    static func isChat(_ url: URL?) -> Bool {
        guard let host = url?.host()?.lowercased() else { return false }
        return url?.scheme == "https" && chat.contains(host)
    }

    /// Google sends signed-out users to its product page, which has no sign-in.
    static func isProductPage(_ url: URL) -> Bool {
        url.scheme == "https" && url.host() == "workspace.google.com"
    }

    static func isSignIn(_ url: URL?) -> Bool {
        url?.scheme == "https" && url?.host() == "accounts.google.com"
    }
}
