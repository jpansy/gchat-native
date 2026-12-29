import AppKit
import Testing
import WebKit
@testable import GChatNative

/// Clicks links in the real chat window, without loading anything from the network.
@MainActor
@Suite struct LinkHandlingTests {
    private final class Opened { var urls: [String] = [] }

    private func click(_ link: String) async throws -> (opened: [String], page: String?) {
        let opened = Opened()
        let window = ChatWindowController(notifier: SystemNotifier(), dataStore: .nonPersistent(), defaults: .tests, openExternally: {
            opened.urls.append($0.absoluteString)
        })
        window.webView.loadHTMLString(link, baseURL: URL(string: "https://chat.google.com/room/AAA"))
        let isReady = "document.readyState === 'complete' && document.links.length > 0"
        for _ in 0..<100 {
            if try await window.webView.evaluateJavaScript(isReady) as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        _ = try await window.webView.evaluateJavaScript("document.links[0].click(); 0")
        for _ in 0..<20 where opened.urls.isEmpty {
            try await Task.sleep(for: .milliseconds(50))
        }
        return (opened.urls, window.webView.url?.absoluteString)
    }

    @Test(arguments: ["", "target=_blank", "target=_blank rel=noopener"])
    func opensALinkInTheBrowserOnce(attributes: String) async throws {
        let result = try await click("<a href='https://example.com/a' \(attributes)>x</a>")
        #expect(result.opened == ["https://example.com/a"])
        #expect(result.page == "https://chat.google.com/room/AAA")
    }

    @Test(arguments: ["", "target=_blank"])
    func handlesOtherLinkTypes(attributes: String) async throws {
        let mail = try await click("<a href='mailto:ada@example.com' \(attributes)>x</a>")
        #expect(mail.opened == ["mailto:ada@example.com"])
        let things = try await click("<a href='things:///add' \(attributes)>x</a>")
        #expect(things.opened.isEmpty)
        #expect(things.page == "https://chat.google.com/room/AAA")
    }
}
