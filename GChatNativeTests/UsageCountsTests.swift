import AppKit
import Testing
@testable import GChatNative

@MainActor
@Suite(.serialized) struct UsageCountsTests {
    private func withCounts(isOn: Bool = true, _ check: (UsageCounts, UserDefaults, Clock) throws -> Void) rethrows {
        let suite = "GChatNativeTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        if isOn { defaults.set(true, forKey: UsageCounts.switchKey) }
        let clock = Clock()
        try check(UsageCounts(defaults: defaults, version: "1.0", now: { clock.now }), defaults, clock)
    }

    final class Clock {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        func pass(minutes: Double) { now += minutes * 60 }
        func pass(days: Double) { now += days * 86400 }
    }

    private func stored(_ defaults: UserDefaults) -> UsageCounts.Stored? {
        defaults.dictionary(forKey: UsageCounts.storageKey) as? UsageCounts.Stored
    }

    private func totals(_ defaults: UserDefaults) -> [UsageCounts.Event: Int] {
        UsageCounts.totals(in: stored(defaults) ?? [:], since: "0000-00-00")
    }

    @Test func countsNothingUnlessTurnedOn() {
        withCounts(isOn: false) { counts, defaults, _ in
            counts.start()
            counts.add(.checkSignedIn)
            counts.addMessage(windowClosedSince: nil)
            #expect(defaults.object(forKey: UsageCounts.storageKey) == nil)
        }
    }

    @Test func deletesTheCountsAtTheNextStartWhenTurnedOff() {
        withCounts { counts, defaults, _ in
            counts.add(.checkSignedIn)
            #expect(totals(defaults) == [.checkSignedIn: 1])
            defaults.removeObject(forKey: UsageCounts.switchKey)
            counts.start()
            #expect(defaults.object(forKey: UsageCounts.storageKey) == nil)
        }
    }

    @Test(arguments: [(29.0, false), (30, false), (31, true), (40, true)])
    func knowsALongClosedWindow(minutes: Double, isLong: Bool) {
        withCounts { counts, defaults, clock in
            let closed = clock.now
            clock.pass(minutes: minutes)
            counts.addMessage(windowClosedSince: closed)
            #expect(totals(defaults) == (isLong ? [.message: 1, .messageWindowLongClosed: 1] : [.message: 1]))
        }
    }

    @Test(arguments: [(9.0, 1), (11, 0)])
    func countsOnlyTheFirstMessageAfterWaking(minutes: Double, expected: Int) {
        withCounts { counts, defaults, clock in
            counts.addMessage(windowClosedSince: nil)
            counts.macWokeUp()
            clock.pass(minutes: minutes)
            counts.addMessage(windowClosedSince: nil)
            counts.addMessage(windowClosedSince: nil)
            #expect(totals(defaults)[.message] == 3)
            #expect(totals(defaults)[.messageAfterWaking] ?? 0 == expected)
        }
    }

    @Test func deletesOldCounts() {
        withCounts { counts, defaults, clock in
            counts.add(.checkSignedIn)
            let first = UsageCounts.day(clock.now)
            clock.pass(days: 60)
            counts.start()
            #expect(stored(defaults)?.keys.contains(first) == true)
            clock.pass(days: 1)
            counts.start()
            #expect(stored(defaults) == [:])
        }
    }

    @Test func deletesOldCountsWithoutARestart() {
        withCounts { counts, defaults, clock in
            counts.add(.checkSignedIn)
            clock.pass(days: 61)
            counts.add(.checkUnclear)
            #expect(totals(defaults) == [.checkUnclear: 1])
        }
    }

    @Test func addsUpOnlyTheDaysSinceTheGivenOne() {
        let counts: UsageCounts.Stored = [
            "2026-12-30": ["1.0": ["message": 5]],
            "2026-12-31": ["1.0": ["message": 1], "1.1": ["message": 2, "fromTheFuture": 9]],
        ]
        #expect(UsageCounts.totals(in: counts, since: "2026-12-31") == [.message: 3])
    }

    @Test func theAppCountsWhatHappens() async throws {
        try await withSimulatedApp { app in
            app.defaults.set(true, forKey: UsageCounts.switchKey)
            try await app.startSignedIn(atLogin: true)
            #expect(totals(app.defaults) == [:])
            try await app.pass(seconds: 5)
            try await app.expect("The start counts") { totals(app.defaults) == [.loginStartHidden: 1] }

            app.now += 40 * 60
            try await app.chat.receive(.init(id: "M1", sender: "Secret Name", text: "Secret text"), in: app.webView)
            try await app.expect("The message counts") { totals(app.defaults)[.message] == 1 }
            #expect(totals(app.defaults)[.messageWindowLongClosed] == 1)

            app.clickDockIcon()
            app.now += 40 * 60
            try await app.chat.receive(.init(id: "M2"), in: app.webView)
            try await app.expect("The message counts") { totals(app.defaults)[.message] == 2 }
            #expect(totals(app.defaults)[.messageWindowLongClosed] == 1)

            app.close()
            app.now += 40 * 60
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
            try await app.chat.receive(.init(id: "M3"), in: app.webView)
            try await app.expect("The message counts") { totals(app.defaults)[.message] == 3 }
            #expect(totals(app.defaults)[.messageWindowLongClosed] == 2)
            #expect(totals(app.defaults)[.messageAfterWaking] == 1)

            _ = try await app.chat.call("setIcon('brand_new')", in: app.webView)
            try await app.expect("The icon counts") { totals(app.defaults)[.unknownIcon] == 1 }

            try await app.pass(seconds: 305)
            #expect(totals(app.defaults)[.checkSignedIn] == 1)
            app.chat.checkResult = .unclear
            try await app.pass(seconds: 305)
            app.chat.checkResult = nil
            app.chat.endSession()
            try await app.pass(seconds: 305)
            try await app.expect("The notice counts") { totals(app.defaults)[.signedOutNotice] == 1 }
            #expect(totals(app.defaults)[.checkUnclear] == 1)
            #expect(totals(app.defaults)[.checkSignedOut] == 1)
            #expect(totals(app.defaults)[.message] == 3)

            // Only the names of the events, numbers, days and the version.
            let kept = try #require(stored(app.defaults))
            #expect(kept.keys.allSatisfy { $0.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil })
            let names = kept.values.flatMap(\.values).flatMap(\.keys)
            #expect(names.allSatisfy { UsageCounts.Event(rawValue: $0) != nil })
            #expect(kept.values.flatMap(\.keys).allSatisfy { $0.wholeMatch(of: /[\d.]+/) != nil })
        }
    }

    @Test func aWindowThatOpensByItselfAfterALoginCounts() async throws {
        try await withSimulatedApp { app in
            app.defaults.set(true, forKey: UsageCounts.switchKey)
            try await app.startSignedIn(atLogin: true)
            // As macOS does it when it restores windows: the app itself does not open it.
            app.window.window?.orderFront(nil)
            try await app.pass(seconds: 5)
            try await app.expect("The start counts") { totals(app.defaults) == [.loginStartWithWindow: 1] }
        }
    }

    @Test func aStartByTheUserIsNoStartAtLogin() async throws {
        try await withSimulatedApp { app in
            app.defaults.set(true, forKey: UsageCounts.switchKey)
            try await app.startSignedIn()
            try await app.pass(seconds: 10)
            #expect(totals(app.defaults) == [:])
        }
    }

    @Test func theAppCountsNothingByDefault() async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn(atLogin: true)
            try await app.chat.receive(.init(), in: app.webView)
            try await app.expect("A notification appears") { !app.messages.isEmpty }
            #expect(app.defaults.object(forKey: UsageCounts.storageKey) == nil)
        }
    }
}
