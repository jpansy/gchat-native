import Testing
@testable import GChatNative

@MainActor
@Suite(.serialized) struct SimulatedSessionTests {
    private func expectSignInPage(_ app: SimulatedApp) async throws {
        try await app.expect("The sign-in page is open") { app.title == "Sign in" && !app.webView.isLoading }
    }

    @Test func aSignedOutStartShowsTheSignInPage() async throws {
        try await withSimulatedApp { app in
            app.start()
            try await expectSignInPage(app)
            try await app.pass(seconds: 10)
            #expect(app.isWindowVisible)
            #expect(app.signedOutNotices == 0)
        }
    }

    enum Sign: CaseIterable { case failedCheck, alert, signInPage }

    @Test(arguments: Sign.allCases)
    func theEndOfASessionNotifiesOnce(sign: Sign) async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            app.close()
            app.chat.endSession()
            switch sign {
            case .failedCheck: break
            case .alert:
                // Google can still answer that the user is signed in.
                app.chat.checkResult = .signedIn
                _ = try await app.chat.call("showAlert()", in: app.webView)
            case .signInPage: app.window.loadChat()
            }
            try await app.pass(seconds: sign == .failedCheck ? 305 : 40)
            try await app.expect("The notice appears") { app.signedOutNotices > 0 }
            try await expectSignInPage(app)
            try await app.pass(seconds: 30)
            #expect(app.signedOutNotices == 1)
            #expect(!app.isWindowVisible)
            #expect(app.dockLabel == "•")

            app.notifier.clicked("signed-out")
            #expect(app.isWindowVisible)
            #expect(app.title == "Sign in")

            app.chat.checkResult = nil
            await app.chat.signIn(in: app.webView)
            try await app.waitForChat()
            try await app.pass(seconds: 10)
            try await app.expect("The dot disappears") { app.dockLabel == nil }
            #expect(app.notifications.delivered.isEmpty)
        }
    }

    @Test func aValidSessionStaysQuiet() async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            app.close()
            let loads = app.chat.loads
            try await app.pass(seconds: 620)
            #expect(app.chat.checks == 2)
            #expect(app.chat.loads == loads)
            #expect(app.signedOutNotices == 0)
        }
    }

    @Test func signingOutRemovesTheAccountQuietly() async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            try await app.chat.receive(.init(), in: app.webView)
            try await app.expect("A notification appears") { !app.notifications.delivered.isEmpty }

            app.window.confirmSignOut()
            let sheet = try #require(app.window.window?.attachedSheet)
            let button = try #require(button("Sign Out", in: sheet.contentView))
            button.performClick(nil)
            try await expectSignInPage(app)
            #expect(await app.store.httpCookieStore.allCookies().isEmpty)
            #expect(app.notifications.delivered.isEmpty)
            app.close()
            try await app.pass(seconds: 10)

            app.start(atLogin: true)
            try await expectSignInPage(app)
            try await app.pass(seconds: 10)
            #expect(app.signedOutNotices == 0)
            #expect(!app.isWindowVisible)
        }
    }

    @Test(arguments: [true, false])
    func aSessionThatEndedWhileTheAppWasOff(atLogin: Bool) async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            app.quit()
            app.chat.endSession()
            app.start(atLogin: atLogin)
            try await expectSignInPage(app)
            try await app.pass(seconds: 10)
            #expect(app.signedOutNotices == (atLogin ? 1 : 0))
            #expect(app.dockLabel == (atLogin ? "•" : nil))
            #expect(app.isWindowVisible == !atLogin)
        }
    }
}
