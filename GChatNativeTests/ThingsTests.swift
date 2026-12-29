import AppKit
import Testing
import WebKit
@testable import GChatNative

@Suite struct ThingsToDoTests {
    private let page = URL(string: "https://chat.google.com/app/home")
    private let message = ChatSelection(
        text: "Please review the PR", groupID: "space/AAAA", threadID: "TTTT", messageID: "MMMM",
        spaceName: "Team", sender: "Anna"
    )

    private func toDo(_ change: (inout ChatSelection) -> Void = { _ in }) -> ThingsToDo {
        var selection = message
        change(&selection)
        return ThingsToDo(selection: selection, page: page)
    }

    @Test func namesTheSpaceAndTheSender() {
        #expect(toDo().title == "Chat: Team / Anna - Please review the PR")
        #expect(toDo { $0.groupID = "dm/AAAA" }.title == "Chat: Anna - Please review the PR")
    }

    @Test func leavesOutUnknownParts() {
        #expect(toDo { $0.sender = nil }.title == "Chat: Team - Please review the PR")
        #expect(toDo { $0.spaceName = nil }.title == "Chat: Anna - Please review the PR")
        #expect(toDo { $0.spaceName = " "; $0.sender = nil }.title == "Chat: Please review the PR")
    }

    @Test func collapsesWhitespaceInTheTitle() {
        let toDo = toDo { $0.text = " One\n\n two\t three " }
        #expect(toDo.title == "Chat: Team / Anna - One two three")
        #expect(toDo.notes.hasPrefix("One\n\n two\t three\n\nhttps://"))
    }

    @Test func cutsTheTitleAfter70Characters() {
        let start = "Chat: Team / Anna - "
        let exact = String(repeating: "👩‍👩‍👧", count: 70 - start.count)
        #expect(toDo { $0.text = exact }.title == start + exact)
        #expect(toDo { $0.text = exact + "x" }.title == start + exact + "...")
        let space = String(repeating: "a", count: 69 - start.count) + " bcd"
        #expect(toDo { $0.text = space }.title == start + String(repeating: "a", count: 69 - start.count) + "...")
    }

    @Test func linksToTheMessage() {
        func link(_ change: (inout ChatSelection) -> Void = { _ in }) -> String? {
            toDo(change).notes.components(separatedBy: "\n\n").last
        }
        #expect(link() == "https://chat.google.com/room/AAAA/TTTT/MMMM")
        #expect(link { $0.groupID = "dm/AAAA" } == "https://chat.google.com/dm/AAAA/TTTT/MMMM")
        #expect(link { $0.messageID = nil } == "https://chat.google.com/room/AAAA/TTTT")
        #expect(link { $0.threadID = "T/ ?" } == "https://chat.google.com/room/AAAA/T%2F%20%3F/MMMM")
        for change: (inout ChatSelection) -> Void in [
            { $0.threadID = nil }, { $0.groupID = nil }, { $0.groupID = "AAAA" }, { $0.groupID = "x/AAAA" },
        ] {
            #expect(link(change) == "https://chat.google.com/app/home")
        }
    }

    @Test func keepsTheLinkInLongNotes() {
        let notes = toDo { $0.text = String(repeating: "👩‍👩‍👧a", count: 5_000) }.notes
        #expect(notes.utf16.count <= 10_000 && notes.utf16.count > 9_980)
        #expect(notes.hasSuffix("…\n\nhttps://chat.google.com/room/AAAA/TTTT/MMMM"))
        #expect(toDo { $0.text = " \n" }.notes == "https://chat.google.com/room/AAAA/TTTT/MMMM")
    }

    @Test func encodesTheAddress() throws {
        let toDo = toDo { $0.text = "A & B + C = 100% #1? ü 🎉\nx&show-quick-entry=false" }
        let address = toDo.url.absoluteString
        let items = try #require(URLComponents(url: toDo.url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(address.hasPrefix("things:///add?title=Chat%3A%20Team%20%2F%20Anna"))
        #expect(!address.contains("+"))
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
        #expect(opened.urls == [ThingsToDo(selection: ChatSelection(text: "Hello"), page: window.webView.url).url])

        _ = try await window.webView.evaluateJavaScript("\(document).getSelection().removeAllRanges(); 0")
        try await waitUntil { !window.canSendToThings }
        #expect(!window.canSendToThings)
        await window.sendToThings()
        #expect(opened.urls.count == 1)
    }

    /// Two messages with the attributes that Google Chat uses.
    private static let conversation = """
        <div data-group-id="space/AAAA"><bdi>Team</bdi></div>
        <div data-group-id="space/AAAA"><div data-topic-id="TTTT">
          <div data-message-multiplat-item-id="x" data-id="M1">
            <span data-message-id="M1" data-name="Anna">Anna</span><p id="one">First text</p></div>
          <div data-message-multiplat-item-id="y" data-id="M2">
            <span data-message-id="M2" data-name="Ben">Ben</span><p id="two">Second text</p></div>
        </div></div>
        """

    private func toDo(html: String, start: String, end: String) async throws -> [String?] {
        let opened = Opened()
        let window = try await window(opened, html: html)
        _ = try await window.webView.evaluateJavaScript("""
            { const range = document.createRange(); const id = (x) => document.getElementById(x);
              range.setStart(\(start)); range.setEnd(\(end));
              getSelection().removeAllRanges(); getSelection().addRange(range); } 0
            """)
        try await waitUntil { window.canSendToThings }
        await window.sendToThings()
        let url = try #require(opened.urls.first)
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.prefix(2).map(\.value) ?? []
    }

    @Test func readsTheMessage() async throws {
        let result = try await toDo(
            html: Self.conversation, start: "id('one').firstChild, 0", end: "id('one').firstChild, 5"
        )
        #expect(result == [
            "Chat: Team / Anna - First", "First\n\nhttps://chat.google.com/room/AAAA/TTTT/M1",
        ])
    }

    @Test func treatsATripleClickAsOneMessage() async throws {
        let result = try await toDo(
            html: Self.conversation, start: "id('one').firstChild, 0", end: "id('two').parentElement, 0"
        )
        #expect(result.first == "Chat: Team / Anna - First text")
        #expect(result.last??.hasSuffix("/room/AAAA/TTTT/M1") == true)
    }

    @Test func linksToTheThreadForSeveralMessages() async throws {
        let result = try await toDo(
            html: Self.conversation, start: "id('one').firstChild, 0", end: "id('two').firstChild, 6"
        )
        #expect(result.first??.hasPrefix("Chat: Team - First text") == true)
        #expect(result.last??.hasSuffix("\n\nhttps://chat.google.com/room/AAAA/TTTT") == true)
    }

    @Test func prefersTheLabelOfTheSpace() async throws {
        let html = Self.conversation + "<div data-group-id='space/AAAA' aria-label='Label'></div>"
        let result = try await toDo(
            html: html, start: "id('two').firstChild, 0", end: "id('two').firstChild, 6"
        )
        #expect(result.first == "Chat: Label / Ben - Second")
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
        #expect(menu.items.map(\.title) == ["Reload", "Copy", "Add Selection to Things"])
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
