import AppKit
import Testing
import WebKit
@testable import GChatNative

/// Loads local addresses in the real chat window, which stays hidden.
@MainActor
@Suite struct LoadRetryTests {
    /// Nothing listens here, so every attempt fails at once.
    private static let closed = URL(string: "https://127.0.0.1:1/")!
    private static let page = URL(string: "data:text/html,<title>Loaded</title>")!

    private func makeWindow(_ url: URL, every interval: Duration) -> ChatWindowController {
        let window = ChatWindowController(
            notifier: SystemNotifier(), startedAtLogin: true,
            dataStore: .nonPersistent(), defaults: .tests
        )
        window.chatURL = url
        window.retryInterval = interval
        return window
    }

    private func wait(for condition: () async -> Bool) async throws -> Bool {
        for _ in 0..<200 {
            if await condition() { return true }
            try await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    private func text(_ window: ChatWindowController) async -> String {
        let result = try? await window.webView.evaluateJavaScript("document.title + document.body.innerText")
        return result as? String ?? ""
    }

    private func showsError(_ window: ChatWindowController) async -> Bool {
        await text(window).contains("could not be loaded")
    }

    @Test func triesAgainUntilAPageHasLoaded() async throws {
        let window = makeWindow(Self.closed, every: .milliseconds(200))
        window.loadChat()
        #expect(try await wait { await showsError(window) })
        #expect(window.isShowingLoadError)
        window.chatURL = Self.page
        #expect(try await wait { await text(window) == "Loaded" })
        #expect(!window.isShowingLoadError)

        // It has stopped: a new address would otherwise be loaded.
        window.chatURL = URL(string: "data:text/html,<title>Again</title>")!
        try await Task.sleep(for: .seconds(1))
        #expect(await text(window) == "Loaded")
        #expect(window.window?.isVisible == false && !window.hasBeenShown)
    }

    @Test func keepsTheErrorPageDuringFailedAttempts() async throws {
        let window = makeWindow(Self.closed, every: .milliseconds(200))
        window.loadChat()
        #expect(try await wait { await showsError(window) })
        // A page that is loaded again would lose this mark.
        _ = try await window.webView.evaluateJavaScript("document.title = 'Same'; 0")
        try await Task.sleep(for: .seconds(1))
        #expect(await text(window).hasPrefix("Same"))
        #expect(window.isShowingLoadError)
        #expect(window.window?.isVisible == false && !window.hasBeenShown)
    }

    @Test func reloadTriesAtOnce() async throws {
        let window = makeWindow(Self.closed, every: .seconds(600))
        window.loadChat()
        #expect(try await wait { await showsError(window) })
        window.chatURL = Self.page
        window.reload()
        #expect(try await wait { await text(window) == "Loaded" })
        #expect(!window.isShowingLoadError)
    }

    /// A server that accepts connections and never answers must not stop the attempts.
    @Test func givesUpOnAnAttemptWithoutAnAnswer() async throws {
        let server = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(server) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let isListening = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(server, $0, size) == 0 && listen(server, 5) == 0 && getsockname(server, $0, &size) == 0
            }
        }
        try #require(isListening)

        let window = makeWindow(Self.closed, every: .milliseconds(200))
        window.retryTimeout = 1
        window.loadChat()
        #expect(try await wait { await showsError(window) })
        window.chatURL = URL(string: "https://127.0.0.1:\(UInt16(bigEndian: address.sin_port))/")!
        #expect(try await wait { window.webView.isLoading })
        window.chatURL = Self.page
        #expect(try await wait { await text(window) == "Loaded" })
    }
}
