import WebKit

/// Finds the alert that Google Chat shows in its page when Google has ended the
/// session. It is recognized by its structure, because its text depends on the language.
@MainActor
enum PageAlert {
    /// A visible alert whose only choice is to continue.
    static let script = """
        const isVisible = (element) => element.getClientRects().length > 0;
        return [...document.querySelectorAll("[role='alertdialog'][aria-modal='true']")].some((alert) =>
          isVisible(alert)
          && [...alert.querySelectorAll("button, [role='button']")].filter(isVisible).length === 1
          && alert.querySelector("input, textarea, [contenteditable='true']") === null);
        """

    static func isShown(in webView: WKWebView) async -> Bool {
        guard GoogleHosts.isChat(webView.url) else { return false }
        let result = try? await webView.callAsyncJavaScript(
            script, in: nil, contentWorld: .world(name: "gchatNative")
        )
        return result as? Bool ?? false
    }
}
