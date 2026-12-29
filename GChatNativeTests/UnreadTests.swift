import Testing
import WebKit
@testable import GChatNative

@MainActor
@Suite struct UnreadTests {
    private static let folder = "https://www.gstatic.com/dynamite/images/favicons_1/chat_2026_logo_"

    @Test(arguments: [
        ("favicon_dot_64px.png", UnreadState.unread), ("favicon_no_dot_16px.png", .none),
        ("favicon_no_dot_64px.png", .none), ("favicon_gray_64px.png", .disconnected), ("new.png", .unknown),
    ])
    func readsTheIconName(name: String, state: UnreadState) {
        #expect(UnreadState(iconAddress: Self.folder + name) == state)
    }

    @Test func ignoresTheFolderName() {
        #expect(UnreadState(iconAddress: "https://example.com/favicon_dot/icon.png") == .unknown)
        #expect(UnreadState(iconAddress: "") == .unknown)
    }

    private final class States { var all: [UnreadState] = [] }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<60 where !condition() {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private func window(_ states: States, at address: String) async throws -> ChatWindowController {
        let window = ChatWindowController(
            notifier: SystemNotifier(), dataStore: .nonPersistent(), defaults: .tests, openExternally: { _ in }
        )
        window.pageIcon.onChange = { states.all.append($0) }
        window.webView.loadHTMLString("""
            <head><link rel="icon" href="\(Self.folder)favicon_no_dot_16px.png">
            <link rel="icon" href="\(Self.folder)favicon_no_dot_64px.png"></head><p>Test</p>
            """, baseURL: URL(string: address))
        try await waitUntil { !window.webView.isLoading }
        return window
    }

    /// Replaces the first icon link, as Google Chat does.
    private func setIcon(_ name: String, in window: ChatWindowController) async throws {
        _ = try await window.webView.evaluateJavaScript("""
            { const link = document.createElement("link"); link.rel = "icon";
              link.href = "\(Self.folder)\(name)";
              document.head.querySelector("link").replaceWith(link); } 0
            """)
    }

    @Test func followsTheIconAndClearsOnANewPage() async throws {
        let states = States()
        let window = try await window(states, at: "https://chat.google.com/")
        try await waitUntil { states.all.count == 1 }
        try await setIcon("favicon_dot_64px.png", in: window)
        try await waitUntil { states.all.count == 2 }
        try await setIcon("favicon_no_dot_64px.png", in: window)
        try await waitUntil { states.all.count == 3 }
        try await setIcon("favicon_dot_64px.png", in: window)
        try await waitUntil { states.all.count == 4 }
        window.webView.loadHTMLString("<p>Signed out</p>", baseURL: nil)
        try await waitUntil { states.all.count == 5 }
        #expect(states.all == [.none, .unread, .none, .unread, .unknown])
    }

    @Test func ignoresIconsOfOtherPages() async throws {
        let states = States()
        let window = try await window(states, at: "https://accounts.google.com/")
        try await setIcon("favicon_dot_64px.png", in: window)
        try await Task.sleep(for: .milliseconds(500))
        #expect(states.all.isEmpty)
    }
}
