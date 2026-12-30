import Foundation

/// Counts per day what the app did, to judge a version by its real use. Off unless
/// someone turns it on for this Mac, see README.md. The counts stay on the Mac and hold
/// only numbers, dates and the version of the app.
@MainActor
final class UsageCounts {
    enum Event: String, CaseIterable {
        case message, messageWindowLongClosed, messageAfterWaking
        case checkSignedIn, checkSignedOut, checkUnclear
        case signedOutNotice
        case loginStartHidden, loginStartWithWindow
        case unknownIcon
    }

    /// Day, version of the app, event.
    typealias Stored = [String: [String: [String: Int]]]

    nonisolated static let switchKey = "KeepsUsageCounts"
    nonisolated static let storageKey = "UsageCounts"
    static let daysKept = 60
    static let longClosed: TimeInterval = 30 * 60
    static let soonAfterWaking: TimeInterval = 10 * 60

    private let defaults: UserDefaults
    private let version: String
    private let now: () -> Date
    /// Until the first message after it.
    private var lastWaking: Date?

    init(
        defaults: UserDefaults,
        version: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
        now: @escaping () -> Date = { Date() }
    ) {
        self.defaults = defaults
        self.version = version
        self.now = now
    }

    var isOn: Bool { defaults.bool(forKey: Self.switchKey) }

    private var stored: Stored { defaults.dictionary(forKey: Self.storageKey) as? Stored ?? [:] }

    /// Call this when the app starts. Removes what must not be kept.
    func start() {
        guard isOn else {
            defaults.removeObject(forKey: Self.storageKey)
            return
        }
        store(stored)
    }

    func add(_ event: Event) {
        guard isOn else { return }
        var counts = stored
        counts[Self.day(now()), default: [:]][version, default: [:]][event.rawValue, default: 0] += 1
        store(counts)
    }

    func macWokeUp() {
        lastWaking = now()
    }

    /// - Parameter windowClosedSince: Nil while the window is open.
    func addMessage(windowClosedSince: Date?) {
        add(.message)
        if let windowClosedSince, now().timeIntervalSince(windowClosedSince) > Self.longClosed {
            add(.messageWindowLongClosed)
        }
        if let lastWaking, now().timeIntervalSince(lastWaking) <= Self.soonAfterWaking {
            add(.messageAfterWaking)
        }
        lastWaking = nil
    }

    private func store(_ counts: Stored) {
        let oldest = Calendar(identifier: .gregorian).date(byAdding: .day, value: -Self.daysKept, to: now())!
        let kept = counts.filter { $0.key >= Self.day(oldest) }
        if kept != stored { defaults.set(kept, forKey: Self.storageKey) }
    }

    /// The order of these texts is the order of the days.
    nonisolated static func day(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    /// The sums from the given day on. An event that did not occur is missing.
    nonisolated static func totals(in stored: Stored, since day: String) -> [Event: Int] {
        var totals: [Event: Int] = [:]
        for versions in stored.filter({ $0.key >= day }).values {
            for (name, count) in versions.values.joined() {
                if let event = Event(rawValue: name) { totals[event, default: 0] += count }
            }
        }
        return totals
    }
}
