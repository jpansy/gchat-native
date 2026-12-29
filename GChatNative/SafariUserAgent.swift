import AppKit

/// Completes WebKit's user agent so that it matches the installed Safari.
///
/// WebKit leaves out the `Version/… Safari/…` part in embedded web views, and
/// Google can refuse sign-in when it is missing.
enum SafariUserAgent {
    static let fallbackVersion = "18.0"

    @MainActor
    static var applicationName: String {
        let safari = NSWorkspace.shared
            .urlForApplication(withBundleIdentifier: "com.apple.Safari")
            .flatMap(Bundle.init(url:))
        let version = safari?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return applicationName(safariVersion: version)
    }

    /// The complete user agent, for requests outside the web view.
    @MainActor
    static var full: String {
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) "
            + applicationName
    }

    static func applicationName(safariVersion: String?) -> String {
        let version = safariVersion.flatMap { candidate in
            candidate.wholeMatch(of: /[0-9]+(\.[0-9]+)*/) == nil ? nil : candidate
        }
        return "Version/\(version ?? fallbackVersion) Safari/605.1.15"
    }
}
