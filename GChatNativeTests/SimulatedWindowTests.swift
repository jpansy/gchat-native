import AppKit
import Testing
@testable import GChatNative

@MainActor
func button(_ title: String, in view: NSView?) -> NSButton? {
    guard let view else { return nil }
    if let button = view as? NSButton, button.title == title { return button }
    return view.subviews.lazy.compactMap { GChatNativeTests.button(title, in: $0) }.first
}

@MainActor
@Suite(.serialized) struct SimulatedWindowTests {
    @Test func closingKeepsThePage() async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            _ = try await app.webView.evaluateJavaScript("window.mark = 'same'; 0")
            app.close()
            #expect(!app.isWindowVisible)
            #expect(!app.delegate.applicationShouldTerminateAfterLastWindowClosed(NSApp))
            app.clickDockIcon()
            #expect(app.isWindowVisible)
            #expect(try await app.webView.evaluateJavaScript("window.mark") as? String == "same")
        }
    }

    @Test func updatesWaitForTheUserAfterAStartAtLogin() async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn(atLogin: true)
            #expect(app.updateStarts == 0)
            app.clickDockIcon()
            #expect(app.updateStarts == 1)
        }
    }

    @Test func theMenusHaveTheUsualCommands() throws {
        let menu = try #require(NSApp.mainMenu)
        let items = menu.items.flatMap { $0.submenu?.items ?? [] }
        let expected: [(String, String, NSEvent.ModifierFlags)] = [
            ("Undo", "z", .command), ("Cut", "x", .command), ("Copy", "c", .command), ("Paste", "v", .command),
            ("Select All", "a", .command), ("Reload", "r", .command), ("Close Window", "w", .command),
            ("Quit gchat-native", "q", .command), ("Add Selection to Things", "t", [.command, .shift]),
        ]
        for (title, key, modifiers) in expected {
            let item = items.first { $0.title == title }
            #expect(item?.keyEquivalent == key, "\(title)")
            #expect(item?.keyEquivalentModifierMask == modifiers, "\(title)")
            #expect(item?.action != nil, "\(title)")
        }
    }

    @Test func theAboutWindowNamesTheAppAndGoogle() throws {
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        AppDelegate().showAbout(nil)
        let about = try #require(NSApp.windows.first { !before.contains(ObjectIdentifier($0)) && $0.isVisible })
        defer { about.close() }
        func texts(_ view: NSView) -> [String] {
            let own = (view as? NSTextField)?.stringValue ?? (view as? NSTextView)?.string
            return (own.map { [$0] } ?? []) + view.subviews.flatMap(texts)
        }
        let text = texts(try #require(about.contentView)).joined(separator: "\n")
        #expect(text.contains("Native macOS wrapper for Google Chat"))
        #expect(text.contains("Unofficial app. Not affiliated with or endorsed by Google."))
    }

    @Test func aSelectionGoesToThings() async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            try await app.chat.receive(.init(), in: app.webView)
            let item = NSMenuItem(title: "", action: #selector(AppDelegate.sendToThings), keyEquivalent: "")
            #expect(!app.delegate.validateMenuItem(item))
            #expect(!app.window.canSendToThings)
            _ = try await app.chat.call("select('M1')", in: app.webView)
            try await app.expect("The selection is known") { app.window.canSendToThings }
            #expect(!app.delegate.validateMenuItem(item))
            // macOS does not give the focus to a test while someone uses another app.
            app.isUserLooking = true
            #expect(app.delegate.validateMenuItem(item))
            await app.window.sendToThings()
            let address = try #require(app.opened.first?.absoluteString.removingPercentEncoding)
            #expect(address.hasPrefix("things:///add?title=Chat: Team / Anna - Please review the PR"))
            #expect(address.contains("https://chat.google.com/room/AAAA/TTTT/M1"))
        }
    }

    private func hint(_ app: SimulatedApp) -> HintBar? {
        app.window.window?.contentView?.subviews.compactMap { $0 as? HintBar }.first { !$0.isHidden }
    }

    @Test func explainsGoogleChatsSettingUntilDismissed() async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            try await app.expect("The hint appears") { hint(app) != nil }
            #expect(button("Open Notification Settings", in: hint(app))?.isHidden != false)
            try #require(button("Dismiss", in: hint(app))).performClick(nil)
            #expect(hint(app) == nil)
            app.start()
            try await app.waitForChat()
            try await Task.sleep(for: .milliseconds(200))
            #expect(hint(app) == nil)
        }
    }

    @Test func theHintAboutThePermissionCanBeDismissed() async throws {
        try await withSimulatedApp { app in
            app.notifications.status = .denied
            try await app.startSignedIn()
            try await app.expect("The hint appears") { hint(app) != nil }
            try #require(button("Dismiss", in: hint(app))).performClick(nil)
            #expect(hint(app) == nil)
            await app.window.refreshNotificationPermission()
            #expect(hint(app) == nil)
        }
    }

    @Test func explainsAMissingPermissionUntilItIsBack() async throws {
        try await withSimulatedApp { app in
            app.notifications.status = .denied
            try await app.startSignedIn()
            try await app.expect("The hint appears") { hint(app) != nil }
            #expect(button("Open Notification Settings", in: hint(app))?.isHidden == false)
            try await app.chat.receive(.init(), in: app.webView)
            #expect(app.messages.isEmpty)
            app.notifications.status = .authorized
            await app.window.refreshNotificationPermission()
            // The other hint takes its place.
            #expect(button("Open Notification Settings", in: hint(app))?.isHidden != false)
        }
    }
}
