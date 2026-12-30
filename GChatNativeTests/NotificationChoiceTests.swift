import AppKit
import Testing
@testable import GChatNative

@MainActor
@Suite(.serialized) struct NotificationChoiceTests {
    @Test func allMessagesUntilChanged() {
        let suite = "GChatNativeTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(NotificationChoice.current(in: defaults) == .allMessages)
        NotificationChoice.importantOnly.save(in: defaults)
        #expect(NotificationChoice.current(in: UserDefaults(suiteName: suite)!) == .importantOnly)
        defaults.set("unknown", forKey: "NotifyAbout")
        #expect(NotificationChoice.current(in: defaults) == .allMessages)
    }

    private func expectCheckmark(
        _ title: String, afterChoosing chosen: String? = nil, in app: SimulatedApp
    ) throws {
        let checked = try choose(chosen, in: app)
        #expect(checked == [title])
    }

    /// Chooses an item as the user does, and returns the titles with a checkmark.
    @discardableResult
    private func choose(_ title: String?, in app: SimulatedApp) throws -> [String] {
        let menu = try #require(MainMenu.notifyAboutItem(target: app.delegate).submenu)
        #expect(menu.items.map(\.title) == ["All Messages", "Important Notices Only"])
        menu.update()
        if let title {
            menu.performActionForItem(at: menu.indexOfItem(withTitle: title))
            menu.update()
        }
        return menu.items.filter { $0.state == .on }.map(\.title)
    }

    @Test func theAppMenuHasTheChoice() throws {
        let appMenu = try #require(NSApp.mainMenu?.items.first?.submenu)
        #expect(appMenu.item(withTitle: "Notify About")?.submenu?.items.count == 2)
    }

    @Test func theCheckmarkMovesAndSurvivesARestart() async throws {
        try await withSimulatedApp { app in
            app.start()
            try expectCheckmark("All Messages", in: app)
            try expectCheckmark("Important Notices Only", afterChoosing: "Important Notices Only", in: app)
            try expectCheckmark("Important Notices Only", afterChoosing: "Important Notices Only", in: app)
            for atLogin in [false, true] {
                app.start(atLogin: atLogin)
                try expectCheckmark("Important Notices Only", in: app)
            }
            try expectCheckmark("All Messages", afterChoosing: "All Messages", in: app)
        }
    }

    @Test(arguments: SimulatedMessageTests.WindowState.allCases)
    func importantOnlyHoldsMessagesBack(state: SimulatedMessageTests.WindowState) async throws {
        try await withSimulatedApp { app in
            NotificationChoice.importantOnly.save(in: app.defaults)
            try await app.startSignedIn(atLogin: state == .neverOpened)
            switch state {
            case .background: #expect(app.isWindowVisible)
            case .minimized:
                app.window.window?.miniaturize(nil)
                try await app.expect("The window is minimized") { app.window.window?.isMiniaturized == true }
            case .closed: app.close()
            case .neverOpened: #expect(!app.window.hasBeenShown)
            }

            try await app.chat.receive(.init(), in: app.webView)
            try await app.expect("The dot appears") { app.dockLabel == "•" }
            // Leave time for a notification.
            try await Task.sleep(for: .milliseconds(300))
            #expect(app.notifications.all.isEmpty)
        }
    }

    @Test func aChangeAppliesToTheNextMessage() async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            let loads = app.chat.loads
            try await app.chat.receive(.init(id: "M1", sender: "Anna"), in: app.webView)
            try await app.expect("The first appears") { app.messages.count == 1 }

            try choose("Important Notices Only", in: app)
            try await app.chat.receive(.init(id: "M2", sender: "Ben"), in: app.webView)
            try await Task.sleep(for: .milliseconds(300))
            #expect(app.messages.map(\.title) == ["Anna"])

            try choose("All Messages", in: app)
            try await app.chat.receive(.init(id: "M3", sender: "Cleo"), in: app.webView)
            try await app.expect("The third appears") { app.messages.count == 2 }
            try await Task.sleep(for: .milliseconds(300))
            #expect(app.messages.map(\.title) == ["Anna", "Cleo"])
            #expect(app.chat.loads == loads)
        }
    }

    @Test(arguments: NotificationChoice.allCases)
    func noticesFromTheAppAlwaysAppear(choice: NotificationChoice) async throws {
        try await withSimulatedApp { app in
            choice.save(in: app.defaults)
            try await app.startSignedIn()
            app.close()
            app.delegate.sendTestNotification(nil)
            try await app.expect("The test notification appears") { app.notifications.all.count == 1 }
            #expect(app.notifications.all.first?.identifier == "test")

            app.chat.endSession()
            try await app.pass(seconds: 305)
            try await app.expect("The notice appears") { app.signedOutNotices == 1 }
            #expect(app.dockLabel == "•")
            #expect(app.notifications.all.allSatisfy { $0.content.sound != nil })
        }
    }
}
