import AppKit
import Testing
@testable import GChatNative

@MainActor
@Suite(.serialized) struct SimulatedMessageTests {
    enum WindowState: CaseIterable { case background, minimized, closed, neverOpened }

    @Test(arguments: WindowState.allCases)
    func aMessageNotifiesOnce(state: WindowState) async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn(atLogin: state == .neverOpened)
            switch state {
            case .background: #expect(app.isWindowVisible)
            case .minimized:
                app.window.window?.miniaturize(nil)
                try await app.expect("The window is minimized") { app.window.window?.isMiniaturized == true }
            case .closed: app.close()
            case .neverOpened: #expect(!app.window.hasBeenShown)
            }
            if state == .closed || state == .neverOpened { #expect(!app.isWindowVisible) }

            try await app.chat.receive(.init(), in: app.webView)
            try await app.expect("A notification appears") { !app.messages.isEmpty }
            try await app.expect("The dot appears") { app.dockLabel == "•" }
            // Leave time for a second one.
            try await Task.sleep(for: .milliseconds(300))
            #expect(app.messages.map(\.title) == ["Anna"])
            #expect(app.messages.map(\.body) == ["Please review the PR"])
            #expect(app.messages.first?.sound == nil)
            #expect(app.isWindowVisible == (state == .background))

            _ = try await app.chat.call("read()", in: app.webView)
            try await app.expect("The dot disappears") { app.dockLabel == nil }
        }
    }

    @Test func addsASoundOnlyIfThePageAsksForOne() async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            try await app.chat.receive(.init(id: "M1", isSilent: true), in: app.webView)
            try await app.chat.receive(.init(id: "M2", isSilent: false), in: app.webView)
            try await app.expect("Both appear") { app.messages.count == 2 }
            #expect(app.messages.map { $0.sound == nil } == [true, false])
        }
    }

    @Test func aClickOpensTheWindowAndReachesThePage() async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            app.close()
            try await app.chat.receive(.init(id: "M1"), in: app.webView)
            try await app.chat.receive(.init(id: "M2", sender: "Ben"), in: app.webView)
            try await app.expect("Both appear") { app.messages.count == 2 }

            app.notifier.clicked(app.notifications.all[1].identifier)
            #expect(app.isWindowVisible)
            var clicked: [String] = []
            for _ in 0..<100 where clicked.isEmpty {
                clicked = try await app.chat.call("clicked", in: app.webView) as? [String] ?? []
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(clicked == ["M2"])
        }
    }

    @Test func aClickBringsTheWindowToTheFront() async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            let other = NSWindow(contentRect: app.window.window!.frame, styleMask: [.titled], backing: .buffered, defer: false)
            other.isReleasedWhenClosed = false
            defer { other.close() }
            // Tests that run at the same time can have windows above both of these.
            @MainActor func front() -> NSWindow? {
                NSApp.orderedWindows.first { $0 === other || $0 === app.window.window }
            }
            other.makeKeyAndOrderFront(nil)
            try await app.expect("Another window is in front") { front() === other }
            try await app.chat.receive(.init(), in: app.webView)
            try await app.expect("A notification appears") { app.messages.count == 1 }

            app.notifier.clicked(app.notifications.all[0].identifier)
            try await app.expect("The chat is in front") { front() === app.window.window }
        }
    }
}
