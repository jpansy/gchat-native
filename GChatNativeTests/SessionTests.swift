import Foundation
import Testing
import WebKit
@testable import GChatNative

@Suite struct SignInCheckTests {
    @Test(arguments: [
        ("https://chat.google.com/app/home", 200, SignInCheck.Result.signedIn),
        ("https://mail.google.com/chat/u/0/", 200, .signedIn),
        ("https://accounts.google.com/v3/signin/identifier?Email=ada", 200, .signedOut),
        ("https://workspace.google.com/products/chat/", 200, .signedOut),
        ("https://accounts.google.com/v3/signin", 503, .unclear),
        ("https://chat.google.com/", 500, .unclear), ("https://example.com/", 200, .unclear),
        ("http://accounts.google.com/", 200, .unclear),
    ])
    func readsTheFinalPage(address: String, status: Int, result: SignInCheck.Result) {
        #expect(SignInCheck.outcome(finalURL: URL(string: address), status: status).result == result)
    }

    @Test func logsOnlyTheHost() {
        let url = URL(string: "https://accounts.google.com/v3/signin?Email=ada@example.com")
        #expect(SignInCheck.outcome(finalURL: url, status: 200).detail == "accounts.google.com")
        #expect(!SignInCheck.outcome(finalURL: url, status: 500).detail.contains("ada"))
        #expect(SignInCheck.outcome(finalURL: nil, status: 200).result == .unclear)
    }
}

/// Runs the monitor with a clock that only moves when a test says so.
@MainActor
@Suite struct SessionMonitorTests {
    @MainActor final class TestClock {
        private var now = Duration.zero
        private var sleepers: [UUID: (deadline: Duration, wake: CheckedContinuation<Void, any Error>)] = [:]

        func sleep(_ duration: Duration) async throws {
            let id = UUID()
            try await withTaskCancellationHandler {
                try await wait(id, until: now + duration)
            } onCancel: {
                Task { @MainActor in self.cancel(id) }
            }
        }

        private func wait(_ id: UUID, until deadline: Duration) async throws {
            try await withCheckedThrowingContinuation { (wake: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    wake.resume(throwing: CancellationError())
                } else {
                    sleepers[id] = (deadline, wake)
                }
            }
        }

        private func cancel(_ id: UUID) {
            sleepers.removeValue(forKey: id)?.wake.resume(throwing: CancellationError())
        }

        func settle() async {
            for _ in 0..<50 { await Task.yield() }
        }

        func advance(_ seconds: Int) async {
            let end = now + .seconds(seconds)
            await settle()
            while let next = sleepers.filter({ $0.value.deadline <= end }).min(by: { $0.value.deadline < $1.value.deadline }) {
                now = next.value.deadline
                sleepers.removeValue(forKey: next.key)
                next.value.wake.resume()
                await settle()
            }
            now = end
        }
    }

    @MainActor final class World {
        let clock = TestClock()
        var result = SignInCheck.Result.signedOut
        var isLooking = false
        var hasAlert = false
        var duringCheck: () -> Void = {}
        var checks = 0, reloads = 0, notifications = 0, clears = 0
        /// What the app keeps between two runs.
        var remembered = false
        var startedAtLogin = false
        lazy var monitor = SessionMonitor(wasOpen: startedAtLogin && remembered, actions: .init(
            check: { [unowned self] in
                checks += 1
                duringCheck()
                return .init(result: result, detail: "test")
            },
            hasAlert: { [unowned self] in hasAlert },
            isUserLooking: { [unowned self] in isLooking },
            reload: { [unowned self] in reloads += 1 },
            showSignedOut: { [unowned self] in notifications += 1 },
            clearSignedOut: { [unowned self] in clears += 1 },
            rememberOpen: { [unowned self] in remembered = $0 },
            sleep: { [clock] in try await clock.sleep($0) }
        ))

        /// Google Chat is open and connected.
        func open() async {
            monitor.start()
            monitor.pageChanged(to: .chat)
            monitor.iconChanged(to: .none)
            await clock.advance(10)
        }
    }

    private let world = World()

    @Test func ignoresAShortDisconnect() async {
        world.isLooking = true
        await world.open()
        world.monitor.iconChanged(to: .disconnected)
        await world.clock.advance(29)
        world.monitor.iconChanged(to: .none)
        await world.clock.advance(120)
        #expect(world.checks == 0)
    }

    @Test(arguments: [SignInCheck.Result.signedIn, .unclear])
    func repeatsTheCheckWithoutAReload(result: SignInCheck.Result) async {
        world.isLooking = true
        world.result = result
        await world.open()
        world.monitor.iconChanged(to: .disconnected)
        await world.clock.advance(30)
        #expect(world.checks == 1)
        await world.clock.advance(120)
        #expect(world.checks == 3)
        #expect(world.reloads == 0 && world.notifications == 0)
    }

    @Test func reloadsOnceUntilConnectedAgain() async {
        await world.open()
        world.monitor.iconChanged(to: .disconnected)
        await world.clock.advance(30)
        #expect(world.reloads == 1 && world.notifications == 1)

        // The reload does not help. The page first shows its normal icon.
        world.monitor.pageChanged(to: .chat)
        world.monitor.iconChanged(to: .none)
        await world.clock.advance(2)
        world.monitor.iconChanged(to: .disconnected)
        await world.clock.advance(200)
        #expect(world.reloads == 1 && world.notifications == 1 && world.clears == 0)

        // Signed in again, then the next expiry.
        world.monitor.pageChanged(to: .signIn)
        world.monitor.pageChanged(to: .chat)
        world.monitor.iconChanged(to: .none)
        await world.clock.advance(5)
        #expect(world.clears == 1)
        world.monitor.iconChanged(to: .disconnected)
        await world.clock.advance(30)
        #expect(world.reloads == 2 && world.notifications == 2)
    }

    @Test func reportsAnAlertThatAppearsInTheBackground() async {
        world.result = .signedIn
        await world.open()
        world.hasAlert = true
        await world.clock.advance(10)
        #expect(world.reloads == 0)
        await world.clock.advance(10)
        #expect(world.reloads == 1 && world.notifications == 1)

        // The page comes back without a session and looks normal until its alert returns.
        world.hasAlert = false
        world.monitor.pageChanged(to: .chat)
        world.monitor.iconChanged(to: .none)
        await world.clock.advance(30)
        world.hasAlert = true
        await world.clock.advance(300)
        #expect(world.reloads == 1 && world.notifications == 1 && world.clears == 0)
    }

    @Test func forgetsTheExpiryWhenThePageStaysConnected() async {
        await world.open()
        world.hasAlert = true
        await world.clock.advance(20)
        world.hasAlert = false
        world.monitor.pageChanged(to: .chat)
        world.monitor.iconChanged(to: .none)
        await world.clock.advance(119)
        #expect(world.clears == 0)
        await world.clock.advance(1)
        #expect(world.clears == 1)
    }

    @Test func forgetsTheExpiryWhenTheAlertCloses() async {
        await world.open()
        world.hasAlert = true
        await world.clock.advance(40)
        #expect(world.notifications == 1 && world.clears == 0)
        world.hasAlert = false
        await world.clock.advance(130)
        #expect(world.clears == 1)
    }

    @Test func ignoresAnAlertThatTheUserCanHaveCaused() async {
        world.result = .signedIn
        world.isLooking = true
        await world.open()
        world.hasAlert = true
        await world.clock.advance(30)
        world.isLooking = false
        await world.clock.advance(60)
        #expect(world.reloads == 0 && world.notifications == 0)

        // Together with a lost connection it is the end of the session.
        world.monitor.iconChanged(to: .disconnected)
        await world.clock.advance(10)
        #expect(world.reloads == 1 && world.notifications == 1)
    }

    @Test func keepsThePageWhenItReconnectsDuringTheCheck() async {
        await world.open()
        world.duringCheck = { world.monitor.iconChanged(to: .unread) }
        world.monitor.iconChanged(to: .disconnected)
        await world.clock.advance(30)
        #expect(world.checks == 1 && world.reloads == 0 && world.notifications == 0)
    }

    @Test func checksInTheBackgroundEveryFiveMinutes() async {
        world.result = .signedIn
        await world.open()
        await world.clock.advance(290)
        #expect(world.checks == 1)
        world.isLooking = true
        await world.clock.advance(300)
        #expect(world.checks == 1)
        world.isLooking = false
        world.result = .signedOut
        await world.clock.advance(300)
        #expect(world.checks == 2 && world.reloads == 1 && world.notifications == 1)

        // The sign-in page after the reload does not notify again.
        world.monitor.pageChanged(to: .signIn)
        await world.clock.advance(600)
        #expect(world.checks == 2 && world.notifications == 1)
    }

    @Test func keepsThePageWhenTheUserReturnsDuringTheCheck() async {
        await world.open()
        world.duringCheck = { world.isLooking = true }
        await world.clock.advance(300)
        #expect(world.checks == 1 && world.reloads == 0 && world.notifications == 0)
    }

    @Test func notifiesWhenGoogleChatGoesToTheSignInPage() async {
        await world.open()
        world.monitor.pageChanged(to: .signIn)
        await world.clock.advance(4)
        #expect(world.notifications == 0)
        world.monitor.pageChanged(to: .signIn)
        await world.clock.advance(5)
        #expect(world.notifications == 1 && world.reloads == 0)
    }

    @Test func ignoresTheSignInPageInOtherCases() async {
        // Start while signed out
        world.monitor.pageChanged(to: .signIn)
        await world.clock.advance(10)
        // Only in passing
        await world.open()
        world.monitor.pageChanged(to: .signIn)
        await world.clock.advance(4)
        world.monitor.pageChanged(to: .chat)
        await world.clock.advance(10)
        // The user is looking
        world.isLooking = true
        world.monitor.pageChanged(to: .signIn)
        await world.clock.advance(10)
        world.isLooking = false
        // The user signed out
        world.monitor.pageChanged(to: .chat)
        world.monitor.userSignedOut()
        world.monitor.pageChanged(to: .other)
        world.monitor.pageChanged(to: .signIn)
        await world.clock.advance(10)
        #expect(world.notifications == 0)
    }

    @Test func notifiesOnceAfterAStartAtLoginWithoutASession() async {
        world.remembered = true
        world.startedAtLogin = true
        world.monitor.start()
        world.monitor.pageChanged(to: .signIn)
        await world.clock.advance(4)
        #expect(world.notifications == 0)
        await world.clock.advance(1)
        #expect(world.notifications == 1)
        world.monitor.pageChanged(to: .signIn)
        await world.clock.advance(600)
        #expect(world.notifications == 1)
        #expect(world.remembered)

        world.monitor.pageChanged(to: .chat)
        world.monitor.iconChanged(to: .none)
        await world.clock.advance(5)
        #expect(world.clears == 1)
    }

    @Test func notifiesWhenTheSignInPageComesAfterAFailedLoad() async {
        world.remembered = true
        world.startedAtLogin = true
        world.monitor.pageChanged(to: .other)
        await world.clock.advance(60)
        #expect(world.notifications == 0)
        world.monitor.pageChanged(to: .signIn)
        await world.clock.advance(5)
        #expect(world.notifications == 1)
    }

    @Test(arguments: [(true, false), (false, true), (false, false)])
    func staysQuietAtOtherStarts(startedAtLogin: Bool, remembered: Bool) async {
        world.remembered = remembered
        world.startedAtLogin = startedAtLogin
        world.monitor.pageChanged(to: .signIn)
        await world.clock.advance(60)
        #expect(world.notifications == 0)
    }

    @Test func staysQuietWhenTheUserSeesTheSignInPage() async {
        world.remembered = true
        world.startedAtLogin = true
        world.isLooking = true
        world.monitor.pageChanged(to: .signIn)
        await world.clock.advance(5)
        world.isLooking = false
        world.monitor.pageChanged(to: .signIn)
        await world.clock.advance(60)
        #expect(world.notifications == 0)
    }

    @Test func remembersUntilTheUserSignsOut() async {
        await world.open()
        #expect(world.remembered)
        world.monitor.userSignedOut()
        #expect(!world.remembered)
        world.monitor.pageChanged(to: .signIn)
        await world.clock.advance(60)
        #expect(!world.remembered && world.notifications == 0)
    }
}

@MainActor
@Suite struct PageAlertTests {
    @Test(arguments: [
        ("<div role=alertdialog aria-modal=true>Sitzung<button>Anmelden</button></div>", true),
        ("<div role=alertdialog aria-modal=true>Delete?<button>No</button><button>Yes</button></div>", false),
        ("<div role=alertdialog aria-modal=true>Name<input><button>OK</button></div>", false),
        ("<div role=alertdialog aria-modal=true style='display:none'>x<button>OK</button></div>", false),
        ("<div role=dialog aria-modal=true>Settings<button>Close</button></div>", false),
        ("<p>Message</p>", false),
    ])
    func recognizesTheStructure(html: String, isAlert: Bool) async throws {
        let webView = WKWebView(frame: .init(x: 0, y: 0, width: 400, height: 300))
        webView.loadHTMLString(html, baseURL: GoogleHosts.chatURL)
        for _ in 0..<100 where webView.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        #expect(await PageAlert.isShown(in: webView) == isAlert)
    }
}
