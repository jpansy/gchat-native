import Foundation
import WebKit
@testable import GChatNative

/// Stands in for Google Chat and its sign-in page, without a network connection.
///
/// It only imitates what the app relies on. If Google changes its pages, this one does
/// not notice, so it has to be adapted to what the real page does.
@MainActor
final class SimulatedChat {
    private static let cookieName = "SimulatedSession"
    private static let productPage = URL(string: "https://workspace.google.com/products/chat/")!

    /// Google can end a session and leave the cookies as they are.
    private(set) var hasEndedSession = false
    /// The page is still open after the end of a session, but the check can say either.
    var checkResult: SignInCheck.Result?
    private(set) var loads = 0
    private(set) var checks = 0

    var edges: ChatWindowEdges {
        var edges = ChatWindowEdges()
        edges.load = { [weak self] webView, request in self?.load(request.url, in: webView) }
        edges.reload = { [weak self] webView in self?.load(webView.url, in: webView) }
        edges.checkSignIn = { [weak self] cookies, _ in
            guard let self else { return .init(result: .unclear, detail: "gone") }
            checks += 1
            return .init(result: checkResult ?? (isSignedIn(cookies) ? .signedIn : .signedOut), detail: "simulated")
        }
        return edges
    }

    private func isSignedIn(_ cookies: [HTTPCookie]) -> Bool {
        !hasEndedSession && cookies.contains { $0.name == Self.cookieName }
    }

    private func load(_ url: URL?, in webView: WKWebView) {
        loads += 1
        Task {
            let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
            if GoogleHosts.isSignIn(url) {
                webView.loadHTMLString(Self.signInPage, baseURL: url)
            } else if isSignedIn(cookies) {
                let isHome = url == GoogleHosts.chatURL
                webView.loadHTMLString(
                    Self.chatPage, baseURL: isHome ? URL(string: "https://chat.google.com/app/home") : url
                )
            } else {
                // Google sends signed-out users to a page without a sign-in.
                webView.loadHTMLString("<title>Product page</title>", baseURL: Self.productPage)
            }
        }
    }

    // MARK: - What happens at Google

    func storeSession(in store: WKWebsiteDataStore) async {
        hasEndedSession = false
        await store.httpCookieStore.setCookie(HTTPCookie(properties: [
            .domain: ".google.com", .path: "/", .name: Self.cookieName, .value: "1", .secure: "TRUE",
            .expires: Date(timeIntervalSinceNow: 86400),
        ])!)
    }

    /// The user completes the sign-in in the window.
    func signIn(in webView: WKWebView) async {
        await storeSession(in: webView.configuration.websiteDataStore)
        load(GoogleHosts.chatURL, in: webView)
    }

    func endSession() {
        hasEndedSession = true
    }

    // MARK: - What the open page does

    struct Message {
        var id = "M1", sender = "Anna", text = "Please review the PR", isSilent = true
    }

    func receive(_ message: Message, in webView: WKWebView) async throws {
        _ = try await webView.callAsyncJavaScript(
            "await simulated.receive(id, sender, text, silent)",
            arguments: [
                "id": message.id, "sender": message.sender, "text": message.text, "silent": message.isSilent,
            ],
            contentWorld: .page
        )
    }

    func call(_ function: String, in webView: WKWebView) async throws -> Any? {
        try await webView.callAsyncJavaScript("return simulated.\(function)", contentWorld: .page)
    }

    static let signInPage = """
        <!DOCTYPE html><title>Sign in</title>
        <link rel="icon" href="https://www.google.com/favicon.ico"><p>Sign in</p>
        """

    /// The names of the icons, the attributes of the messages, the way notifications are
    /// shown and clicked and the structure of the alert were observed in December 2026.
    static let chatPage = """
        <!DOCTYPE html>
        <head><title>Chat</title>
        <link rel="icon" href="https://www.gstatic.com/dynamite/images/favicons_1/chat_2026_logo_favicon_no_dot_16px.png">
        </head>
        <div data-group-id="space/AAAA"><bdi>Team</bdi></div>
        <div data-group-id="space/AAAA"><div data-topic-id="TTTT" id="messages"></div></div>
        <script>
        const simulated = {
          clicked: [],
          setIcon(name) {
            const link = document.createElement("link");
            link.rel = "icon";
            link.href = `https://www.gstatic.com/dynamite/images/favicons_1/chat_2026_logo_favicon_${name}_16px.png`;
            document.head.querySelector("link").replaceWith(link);
          },
          async receive(id, sender, text, silent) {
            const message = document.createElement("div");
            message.dataset.messageMultiplatItemId = id;
            message.dataset.id = id;
            const name = document.createElement("span");
            name.dataset.messageId = id;
            name.dataset.name = name.textContent = sender;
            const paragraph = document.createElement("p");
            paragraph.textContent = text;
            message.append(name, paragraph);
            document.getElementById("messages").append(message);
            this.setIcon("dot");
            if (Notification.permission !== "granted") return;
            await ServiceWorkerRegistration.prototype.showNotification.call(
              {}, sender, { body: text, tag: id, silent, data: { id } });
          },
          read() { this.setIcon("no_dot"); },
          disconnect() { this.setIcon("gray"); },
          showAlert() {
            const alert = document.createElement("div");
            alert.setAttribute("role", "alertdialog");
            alert.setAttribute("aria-modal", "true");
            alert.innerHTML = "<p>Signed out</p><button>Continue</button>";
            document.body.append(alert);
          },
          select(id) {
            getSelection().selectAllChildren(document.querySelector(`[data-id="${id}"] p`));
          },
        };
        navigator.serviceWorker?.addEventListener("message", (event) => {
          if (event.data.type === "notificationClick") simulated.clicked.push(event.data.notification.id);
        });
        </script>
        """
}
