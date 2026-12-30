// Prints the counts of the installed app. Compiled and started by scripts/usage-report.sh.

import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

func title(_ event: UsageCounts.Event) -> String {
    switch event {
    case .message: "Messages passed to macOS"
    case .messageWindowLongClosed: "  with the window closed for more than 30 minutes"
    case .messageAfterWaking: "  first one within 10 minutes of waking up"
    case .checkSignedIn: "Sign-in checks: signed in"
    case .checkSignedOut: "Sign-in checks: signed out"
    case .checkUnclear: "Sign-in checks: unclear"
    case .signedOutNotice: "Notifications about being signed out"
    case .loginStartHidden: "Starts at login without a window"
    case .loginStartWithWindow: "Starts at login with a window"
    case .unknownIcon: "Unknown page icons"
    }
}

guard CommandLine.arguments.count == 2 else { fail("name the first day, such as 2026-12-31") }
let since = CommandLine.arguments[1]
guard since.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil,
      let date = try? Date(since + "T12:00:00Z", strategy: .iso8601), date.ISO8601Format().hasPrefix(since)
else { fail("\(since) is not a day like 2026-12-31") }

let domain = ProcessInfo.processInfo.environment["GCHAT_NATIVE_DOMAIN"] ?? "io.github.jpansy.gchat-native"
guard let defaults = UserDefaults(suiteName: domain) else { fail("the settings of \(domain) cannot be read") }
guard defaults.bool(forKey: UsageCounts.switchKey) else {
    fail("the counts are off; README.md says how to turn them on")
}

let stored = (defaults.dictionary(forKey: UsageCounts.storageKey) as? UsageCounts.Stored ?? [:])
    .filter { $0.key >= since }
let versions = Set(stored.values.flatMap(\.keys)).sorted()
print("Since \(since), days with counts: \(stored.count), versions: "
    + (versions.isEmpty ? "none" : versions.joined(separator: ", ")) + "\n")
let totals = UsageCounts.totals(in: stored, since: since)
for event in UsageCounts.Event.allCases {
    let name = title(event).padding(toLength: 52, withPad: " ", startingAt: 0)
    print(name + (totals[event].map(String.init) ?? "not seen"))
}
