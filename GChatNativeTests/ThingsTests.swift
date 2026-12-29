import AppKit
import Testing
import WebKit
@testable import GChatNative

@Suite struct ThingsToDoTests {
    private let page = URL(string: "https://chat.google.com/u/0/app/chat/AAA?x=1#y")
    private let link = "https://chat.google.com/u/0/app/chat/AAA"

    @Test func usesOneLineAsTheTitle() {
        let toDo = ThingsToDo(selection: "  Call Ada \n", page: page)
        #expect(toDo?.title == "Call Ada")
        #expect(toDo?.notes == link)
    }

    @Test func putsTheOtherLinesInTheNotes() {
        let toDo = ThingsToDo(selection: "\n\r\nFirst\nSecond\n\nThird\n", page: page)
        #expect(toDo?.title == "First")
        #expect(toDo?.notes == "Second\n\nThird\n\n\(link)")
    }

    @Test(arguments: ["", " \n\t\n "])
    func needsText(selection: String) {
        #expect(ThingsToDo(selection: selection, page: page) == nil)
    }

    @Test func shortensLongText() throws {
        let long = String(repeating: "👩‍👩‍👧a", count: 5_000)
        let toDo = try #require(ThingsToDo(selection: "\(long)\n\(long)", page: page))
        #expect(toDo.title.utf16.count <= 4_000 && toDo.title.utf16.count > 3_980)
        #expect(toDo.title.hasSuffix("…"))
        #expect(toDo.notes.utf16.count <= 10_000 && toDo.notes.utf16.count > 9_980)
        #expect(toDo.notes.hasSuffix("…\n\n\(link)"))
        #expect(ThingsToDo.shortened("abcd", to: 4) == "abcd")
        #expect(ThingsToDo.shortened("abcde", to: 4) == "abc…")
    }

    @Test func linksToGoogleChatWithoutAConversation() {
        for address in [nil, "https://chat.google.com/", "https://example.com/a"] {
            #expect(ThingsToDo.link(to: address.flatMap { URL(string: $0) }) == GoogleHosts.chatURL)
        }
    }

    @Test func encodesTheAddress() throws {
        let text = "A & B + C = 100% #1? ü 🎉\nx&show-quick-entry=false"
        let toDo = try #require(ThingsToDo(selection: text, page: page))
        let items = try #require(URLComponents(url: toDo.url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(toDo.url.absoluteString.hasPrefix("things:///add?"))
        #expect(!toDo.url.absoluteString.contains("+"))
        #expect(items.map(\.name) == ["title", "notes", "show-quick-entry"])
        #expect(items.map(\.value) == [toDo.title, toDo.notes, "true"])
    }
}

@MainActor
@Suite struct SendToThingsTests {
    private final class Opened { var urls: [URL] = [] }

    private func window(_ opened: Opened, html: String) async throws -> ChatWindowController {
        let window = ChatWindowController(
            notifier: SystemNotifier(), dataStore: .nonPersistent(),
            openExternally: { opened.urls.append($0) }, isThingsInstalled: { true }
        )
        window.webView.loadHTMLString(html, baseURL: URL(string: "https://chat.google.com/app/chat/AAA"))
        for _ in 0..<100 where window.webView.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        return window
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<60 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
    }

    @Test(arguments: ["document", "document.querySelector('iframe').contentDocument"])
    func sendsTheSelection(document: String) async throws {
        let opened = Opened()
        let window = try await window(opened, html: "<p>Hello</p><iframe srcdoc='<p>Hello</p>'></iframe>")
        #expect(!window.canSendToThings)
        let select = "{ const d = \(document); d.getSelection().selectAllChildren(d.querySelector('p')); } 0"
        _ = try await window.webView.evaluateJavaScript(select)
        try await waitUntil { window.canSendToThings }
        #expect(window.canSendToThings)
        await window.sendToThings()
        #expect(opened.urls == [ThingsToDo(selection: "Hello", page: window.webView.url)?.url])

        _ = try await window.webView.evaluateJavaScript("\(document).getSelection().removeAllRanges(); 0")
        try await waitUntil { !window.canSendToThings }
        #expect(!window.canSendToThings)
        await window.sendToThings()
        #expect(opened.urls.count == 1)
    }

    @Test func addsTheContextMenuItemOnlyForSelectedText() {
        let webView = ChatWebView()
        webView.onSendToThings = {}
        let menu = NSMenu()
        menu.addItem(withTitle: "Reload", action: nil, keyEquivalent: "")
        webView.addSendToThings(to: menu)
        #expect(menu.items.count == 1)
        let copy = menu.addItem(withTitle: "Copy", action: nil, keyEquivalent: "")
        copy.identifier = NSUserInterfaceItemIdentifier("WKMenuItemIdentifierCopy")
        webView.addSendToThings(to: menu)
        #expect(menu.items.map(\.title) == ["Reload", "Copy", "Send to Things"])
    }
}

@Suite struct SessionSignalsTests {
    @Test func findsOnlyGooglesSignInCookies() {
        func cookie(_ name: String, _ domain: String, _ value: String = "x") -> HTTPCookie {
            HTTPCookie(properties: [.name: name, .domain: domain, .path: "/", .value: value])!
        }
        #expect(SessionSignals.signInCookies(in: [
            cookie("SID", ".google.com"), cookie("SAPISID", ".example.com"), cookie("NID", ".google.com"),
            cookie("__Secure-1PSID", ".google.com", ""),
        ]) == ["SID"])
    }
}
