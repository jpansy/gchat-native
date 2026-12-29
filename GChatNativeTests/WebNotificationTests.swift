import AppKit
import Testing
import WebKit
@testable import GChatNative

/// Runs the page script in a real web view, with a recorder in place of the
/// notification center.
@MainActor
@Suite struct WebNotificationTests {
    final class Recorder: NSObject, WKScriptMessageHandlerWithReply {
        var messages: [NotificationMessage] = []
        var usedAPIs: [NotificationAPI] = []

        func userContentController(
            _ controller: WKUserContentController, didReceive message: WKScriptMessage
        ) async -> (Any?, String?) {
            guard let parsed = NotificationMessage(body: message.body) else { return (nil, "Invalid") }
            if case .used(let api) = parsed {
                usedAPIs.append(api)
            } else {
                messages.append(parsed)
            }
            return (parsed == .requestPermission ? "granted" : nil, nil)
        }
    }

    final class LoadWaiter: NSObject, WKNavigationDelegate {
        var continuation: CheckedContinuation<Void, Never>?

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            continuation?.resume()
            continuation = nil
        }
    }

    let recorder = Recorder()

    private func page(
        at url: String = "https://chat.google.com/", permission: WebNotificationPermission = .granted
    ) async throws -> WKWebView {
        let configuration = ChatWindowController.makeConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addScriptMessageHandler(
            recorder, contentWorld: .page, name: NotificationBridge.handlerName
        )
        configuration.userContentController.addUserScript(
            NotificationBridge.makeUserScript(permission: permission)
        )
        let webView = WKWebView(
            frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: configuration
        )
        let waiter = LoadWaiter()
        webView.navigationDelegate = waiter
        let baseURL = try #require(URL(string: url))
        await withCheckedContinuation { continuation in
            waiter.continuation = continuation
            webView.loadHTMLString("<p>Test</p>", baseURL: baseURL)
        }
        return webView
    }

    private func run(_ script: String, in webView: WKWebView) async throws -> Any? {
        try await webView.callAsyncJavaScript(script, contentWorld: .page)
    }

    @Test func forwardsANotification() async throws {
        let webView = try await page()
        _ = try await run("""
            const n = new Notification("Ada", { body: "Hi", tag: "t1" });
            await new Promise((resolve) => { n.onshow = resolve; });
            """, in: webView)
        #expect(recorder.messages == [
            .show(ChatNotification(identifier: "tag:t1", title: "Ada", body: "Hi")),
        ])
    }

    @Test func reportsAClickToThePage() async throws {
        let webView = try await page()
        let clicks = try await run("""
            let clicks = 0;
            const n = new Notification("Ada", { tag: "t1" });
            n.onclick = () => { clicks += 1; };
            n.addEventListener("click", () => { clicks += 10; });
            for (const detail of ["tag:t1", "tag:other"]) {
              window.dispatchEvent(new CustomEvent("\(NotificationBridge.handlerName).click", { detail }));
            }
            return clicks;
            """, in: webView)
        #expect(clicks as? Int == 11)
    }

    @Test func forwardsClosing() async throws {
        let webView = try await page()
        _ = try await run("""
            const n = new Notification("Ada", { tag: "t1" });
            n.close();
            n.close();
            await Notification.requestPermission();
            """, in: webView)
        #expect(recorder.messages.filter { $0 == .close(identifier: "tag:t1") }.count == 1)
    }

    @Test func asksForPermission() async throws {
        let webView = try await page(permission: .default)
        let values = try await run("""
            const before = Notification.permission;
            const query = await navigator.permissions.query({ name: "notifications" });
            const state = query.state;
            const answer = await Notification.requestPermission();
            return [before, state, answer, Notification.permission, query.state];
            """, in: webView)
        #expect(values as? [String] == ["default", "prompt", "granted", "granted", "granted"])
    }

    @Test func doesNotNotifyWithoutPermission() async throws {
        let webView = try await page(permission: .denied)
        let failed = try await run("""
            const n = new Notification("Ada");
            return await new Promise((resolve) => { n.onerror = () => resolve(true); });
            """, in: webView)
        #expect(failed as? Bool == true)
        #expect(recorder.messages.isEmpty)
    }

    @Test func reportsAServiceWorkerNotificationClickToThePage() async throws {
        let webView = try await page()
        let result = try await run("""
            const registration = ServiceWorkerRegistration.prototype;
            const messages = [];
            navigator.serviceWorker.addEventListener("message", (event) => messages.push(event.data));
            await registration.showNotification.call({}, "Ada", { tag: "t1", data: "d1" });
            await registration.showNotification.call({}, "Bob", { tag: "t2", data: "d2" });
            new Notification("Not from the service worker", { tag: "t3" });
            const all = await registration.getNotifications.call({});
            const tagged = await registration.getNotifications.call({}, { tag: "t2" });
            window.dispatchEvent(new CustomEvent(
              "\(NotificationBridge.handlerName).click", { detail: "tag:t1" }
            ));
            const left = await registration.getNotifications.call({});
            return JSON.stringify([
              all.map((n) => n.tag), tagged.map((n) => n.data), messages, left.map((n) => n.tag),
            ]);
            """, in: webView)
        #expect(result as? String == """
            [["t1","t2"],["d2"],[{"type":"notificationClick","notification":"d1"}],["t2"]]
            """)
    }

    @Test func reportsEachUsedAPIOnce() async throws {
        let webView = try await page()
        _ = try await run("""
            Notification.permission;
            Notification.permission;
            await navigator.permissions.query({ name: "notifications" });
            await Notification.requestPermission();
            """, in: webView)
        // Each report is handled by its own task, so the order can differ.
        #expect(recorder.usedAPIs.count == 3)
        #expect(Set(recorder.usedAPIs) == [.permission, .permissionsQuery, .requestPermission])
    }

    @Test func leavesSignInPagesUnchanged() async throws {
        let webView = try await page(at: "https://accounts.google.com/")
        // Some macOS versions have a built-in Notification that denies everything.
        let isUntouched = try await run("""
            return !window.Notification || String(window.Notification).includes("[native code]");
            """, in: webView)
        #expect(isUntouched as? Bool == true)
    }

    @Test func forwardsServiceWorkerNotifications() async throws {
        let webView = try await page()
        _ = try await run("""
            const show = ServiceWorkerRegistration.prototype.showNotification;
            await show.call({}, "Ada", { body: "Hi", tag: "t1" });
            await Notification.requestPermission();
            """, in: webView)
        #expect(recorder.messages.first
            == .show(ChatNotification(identifier: "tag:t1", title: "Ada", body: "Hi")))
    }

    @Test func identifiesAsSafari() async throws {
        let webView = try await page()
        let agent = try #require(try await run("return navigator.userAgent;", in: webView) as? String)
        #expect(agent.contains("Macintosh"))
        #expect(agent.contains(/Version\/[0-9.]+ Safari\/605\.1\.15$/))
    }

    @Test func keepsRunningWhileTheWindowIsClosed() async throws {
        let webView = try await page()
        let window = NSWindow(
            contentRect: webView.frame, styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = webView
        window.orderFront(nil)
        _ = try await run("window.ticks = 0; setInterval(() => { window.ticks += 1; }, 500);", in: webView)
        window.close()
        try await Task.sleep(for: .seconds(1))
        let before = try #require(try await run("return window.ticks;", in: webView) as? Int)
        try await Task.sleep(for: .seconds(5))
        let after = try #require(try await run("return window.ticks;", in: webView) as? Int)
        #expect(after - before >= 3)
    }
}
