import AppKit
import WebKit

/// Where the chat window touches the network, the clock and the focus of macOS.
/// Tests replace these, so that everything in between is the code that ships.
@MainActor
struct ChatWindowEdges {
    var load: (WKWebView, URLRequest) -> Void = { $0.load($1) }
    var reload: (WKWebView) -> Void = { $0.reload() }
    var checkSignIn: ([HTTPCookie], String) async -> SignInCheck.Outcome = {
        await SignInCheck.run(cookies: $0, userAgent: $1)
    }
    var sleep: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    var now: () -> Date = { Date() }
    /// Whether the window is visible and focused.
    var isUserLooking: (NSWindow) -> Bool = { NSApp.isActive && $0.isVisible && $0.isKeyWindow }
}
