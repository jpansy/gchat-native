import Foundation

/// Decides where links and new windows open.
enum LinkPolicy {
    enum Decision: Equatable {
        /// Load this address in the app window.
        case app(URL)
        /// Open it in the default browser or mail app.
        case external
        case ignore
    }

    /// - Parameter page: The address that the web view reports. While a server
    ///   redirect is being decided, that is already the target, so a sign-in that
    ///   started with a click in Google Chat stays in the app.
    static func decision(for target: URL, from page: URL?, isNewWindow: Bool) -> Decision {
        switch target.scheme?.lowercased() {
        case "http", "https": break
        case "mailto": return .external
        default: return .ignore
        }

        guard GoogleHosts.isChat(page) else {
            // This is a sign-in. An organization can use any address for it, but
            // Google's own help and privacy links are not part of it.
            let isHelp = isNewWindow && GoogleHosts.isSignIn(page) && isOtherGoogleSite(target)
            return isHelp ? .external : .app(target)
        }
        if GoogleHosts.isSignIn(target) { return .app(target) }
        if let conversation = conversationURL(for: target) { return .app(conversation) }
        return .external
    }

    /// Returns the address to load if the link leads to Google Chat.
    static func conversationURL(for url: URL) -> URL? {
        guard url.scheme?.lowercased() == "https" else { return nil }
        switch url.host()?.lowercased() {
        case "chat.google.com":
            // Attachments are served from /api, also below /u/0.
            return url.pathComponents.contains("api") ? nil : url
        case "mail.google.com":
            if url.path().hasPrefix("/chat/") { return url }
            return conversationURL(forGmailFragment: url.fragment() ?? "")
        default:
            return nil
        }
    }

    /// Gmail shows conversations at addresses that end in #chat/dm/… or
    /// #chat/space/…
    private static func conversationURL(forGmailFragment fragment: String) -> URL? {
        let parts = fragment.split(separator: "/")
        guard parts.count >= 3, parts[0] == "chat" else { return nil }
        switch parts[1] {
        case "dm": return GoogleHosts.chatURL.appending(components: "dm", String(parts[2]))
        case "space": return GoogleHosts.chatURL.appending(components: "room", String(parts[2]))
        default: return nil
        }
    }

    private static func isOtherGoogleSite(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        return host.hasSuffix(".google.com") && !GoogleHosts.isSignIn(url) && !GoogleHosts.isChat(url)
    }
}
