import Foundation
import WebKit
#if !CHECK_VERSION
@testable import GChatNative
#endif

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
    /// The page cannot be reached, as without a network.
    var isOffline = false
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
        if isOffline {
            // Nothing listens there, so the load fails as it does without a network.
            webView.load(URLRequest(url: URL(string: "https://127.0.0.1:1/")!))
            return
        }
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
        <!DOCTYPE html><title>Sign in</title><style>body { background: rgb(240, 244, 249); }</style>
        <link rel="icon" href="https://www.google.com/favicon.ico"><p>Sign in</p>
        """

    /// The names of the icons, the attributes of the messages, the way notifications are
    /// shown and clicked and the structure of the alert were observed in December 2026.
    /// The real page scrolls to a sent message and replaces its element about 400 ms later,
    /// which moves the list back in WebKit. `conversation` can also not scroll at all, or
    /// let the message grow afterwards.
    static let chatPage = """
        <!DOCTYPE html>
        <head><title>Chat</title>
        <link rel="icon" href="https://www.gstatic.com/dynamite/images/favicons_1/chat_2026_logo_favicon_no_dot_16px.png">
        <style>
          body { margin: 0; background: white; }
          header { height: 64px; background: rgb(248, 250, 253); }
          [data-theme=dark] header { background: rgb(30, 31, 32); }
          @media (prefers-color-scheme: dark) {
            [data-theme=system] header { background: rgb(30, 31, 32); }
          }
          section { float: left; width: 200px; }
          .list { height: 300px; overflow-y: auto; display: flex; flex-direction: column; }
          .content { display: flex; flex-direction: column; flex-grow: 1; justify-content: flex-end; }
          .area { position: relative; }
          .area > div { height: 40px; overflow: hidden; }
          .list p { margin: 0; }
        </style>
        </head>
        <header></header>
        <div data-group-id="space/AAAA"><bdi>Team</bdi></div>
        <section data-group-id="space/AAAA"><div data-topic-id="TTTT" class="list" id="messages"><div class="content"><div class="area"></div></div></div>
          <div id="messagesBox" contenteditable="true"></div><button id="messagesSend">Send</button></section>
        <section data-group-id="space/AAAA"><div data-topic-id="UUUU" class="list" id="thread"><div class="content"><div class="area"></div></div></div>
          <div id="threadBox" contenteditable="true"></div><button id="threadSend">Send</button></section>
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
            conversation.area("messages").append(message);
            this.setIcon("dot");
            if (Notification.permission !== "granted") return;
            await ServiceWorkerRegistration.prototype.showNotification.call(
              {}, sender, { body: text, tag: id, silent, data: { id } });
          },
          read() { this.setIcon("no_dot"); },
          setTheme(name) { document.documentElement.dataset.theme = name; },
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
        const conversation = {
          count: 0, scrollsItself: false, endsBefore: 0, growsTo: 0, height: 0,
          /** What the page does with its list after a new message, or null. */
          afterAdd: null,
          /** How often the page found its list moved by someone else. */
          moved: 0,
          /** When the page replaces the element of a new message, and for how long it is missing. */
          replacesAfter: 0, missingFor: 0,
          list: (name) => document.getElementById(name),
          area: (name) => document.querySelector(`#${name} .area`),
          box: (name) => document.getElementById(name + "Box"),
          /** Twenty messages in each list, scrolled to the end. */
          fill() {
            for (const name of ["messages", "thread"]) {
              for (let i = 0; i < 20; i++) this.add(name);
              this.list(name).scrollTop = 1e6;
            }
          },
          add(name, isFirst = false) {
            const message = document.createElement("div");
            message.dataset.messageMultiplatItemId = `S${++this.count}`;
            const list = this.list(name);
            if (this.height) message.style.height = this.height + "px";
            const area = this.area(name);
            isFirst ? area.prepend(message) : area.append(message);
            if (this.scrollsItself) list.scrollTop = list.scrollHeight - list.clientHeight - this.endsBefore;
            if (!isFirst) this.afterAdd?.(name);
            if (this.replacesAfter) setTimeout(() => this.replace(message), this.replacesAfter);
            if (this.growsTo) setTimeout(() => { message.style.height = this.growsTo + "px"; }, 800);
          },
          /** The real page does this about 400 ms after the message appears. */
          replace(message) {
            const next = message.nextSibling, area = message.parentElement;
            message.remove();
            // Asking for the size makes WebKit lay out the page without the message.
            area.parentElement.parentElement.scrollHeight;
            const insert = () => area.insertBefore(message.cloneNode(true), next);
            this.missingFor ? setTimeout(insert, this.missingFor) : insert();
          },
          /** Follows the list from now on: how far it moved back, and how often it moved down. */
          track(name) {
            const list = this.list(name), result = { back: 0, down: 0 };
            let top = list.scrollTop;
            setInterval(() => {
              const way = list.scrollTop - top;
              top = list.scrollTop;
              if (way < -1) result.back = Math.max(result.back, Math.round(-way));
              if (way > 1) result.down++;
            }, 10);
            return result;
          },
          /** Puts the list where the page wants it, and notices if it was somewhere else. */
          place(list, top, expected) {
            if (Math.abs(list.scrollTop - expected) > 1) this.moved++;
            list.scrollTop = top;
            return list.scrollTop;
          },
          /** Scrolls every 100 ms to the same place before the end. */
          pull(name, before, duration) {
            const list = this.list(name), start = Date.now();
            const target = () => list.scrollHeight - list.clientHeight - before;
            let top = this.place(list, target(), list.scrollTop);
            const timer = setInterval(() => {
              if (Date.now() - start > duration) return clearInterval(timer);
              top = this.place(list, target(), top);
            }, 100);
          },
          /** Scrolls in small steps to a place before the end. */
          glide(name, before, duration) {
            const list = this.list(name), start = Date.now(), from = list.scrollTop;
            const way = list.scrollHeight - list.clientHeight - before - from;
            let top = from;
            const timer = setInterval(() => {
              const part = Math.min((Date.now() - start) / duration, 1);
              top = this.place(list, from + way * part, top);
              if (part === 1) clearInterval(timer);
            }, 16);
          },
          /** Builds the list again and keeps its position. */
          rebuild(name, times) {
            const list = this.list(name), top = list.scrollTop;
            const timer = setInterval(() => {
              if (Math.abs(list.scrollTop - top) > 1) this.moved++;
              const area = this.area(name);
              area.replaceChildren(...[...area.children].map((message) => message.cloneNode(true)));
              list.scrollTop = top;
              if (--times === 0) clearInterval(timer);
            }, 300);
          },
          post(name) {
            this.box(name).textContent = "";
            setTimeout(() => this.add(name), 200);
          },
          type(name, text) { this.box(name).textContent = text; },
          press(name, options = {}) {
            this.box(name).dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", bubbles: true, ...options }));
          },
          send(name) { this.type(name, "Hello"); this.press(name); },
          /** How much of the list is out of view below. */
          hidden(name) {
            const list = this.list(name);
            return Math.round(list.scrollHeight - list.clientHeight - list.scrollTop);
          },
        };
        for (const name of ["messages", "thread"]) {
          conversation.box(name).addEventListener("keydown", (event) => {
            if (event.key === "Enter" && !event.shiftKey && !event.isComposing) conversation.post(name);
          });
          document.getElementById(name + "Send").addEventListener("click", () => conversation.post(name));
        }
        navigator.serviceWorker?.addEventListener("message", (event) => {
          if (event.data.type === "notificationClick") simulated.clicked.push(event.data.notification.id);
        });
        </script>
        """
}
