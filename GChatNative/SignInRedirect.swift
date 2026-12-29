import Foundation

/// Decides when to replace Google's product page with the sign-in page.
///
/// Google sends signed-out users to a product page without a sign-in. Accounts
/// that cannot use Google Chat end up there too, even after signing in, so the
/// redirect happens only once until Google Chat has loaded.
struct SignInRedirect {
    private var hasRedirected = false

    /// Call this for each navigation of the main frame.
    mutating func shouldRedirect(from url: URL) -> Bool {
        guard GoogleHosts.isProductPage(url), !hasRedirected else { return false }
        hasRedirected = true
        return true
    }

    /// Call this when a page has loaded. After Google Chat has loaded, a visit to
    /// the product page means that the user has signed out.
    mutating func didLoad(_ url: URL?) {
        if url?.host() == GoogleHosts.chatURL.host() {
            hasRedirected = false
        }
    }

    mutating func reset() {
        hasRedirected = false
    }
}
