// Starts the check version once for each run, collects the results and ends it if it
// takes too long. Compiled and started by scripts/check-on-mac.sh.

import AppKit
import Carbon

let app = URL(fileURLWithPath: CommandLine.arguments[1])
let reports = URL(fileURLWithPath: CommandLine.arguments[2])
let limit: TimeInterval = 180
let deadline = Date(timeIntervalSinceNow: limit)
let installedID = "io.github.jpansy.gchat-native"

func installedApps() -> Set<pid_t> {
    Set(NSRunningApplication.runningApplications(withBundleIdentifier: installedID).map(\.processIdentifier))
}

func start(_ run: CheckRun, report: URL) async throws -> NSRunningApplication {
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.arguments = [run.rawValue, report.path]
    configuration.createsNewApplicationInstance = true
    configuration.addsToRecentItems = false
    configuration.activates = !run.startsAtLogin
    if run.startsAtLogin {
        // macOS adds this marker when it opens the login items.
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenApplication),
            targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        event.setParam(
            NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem)),
            forKeyword: AEKeyword(keyAEPropData)
        )
        configuration.appleEvent = event
    }
    return try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
}

/// Returns why the run ended early, if it did.
func finish(_ run: CheckRun, report: URL) async -> String? {
    guard Date() < deadline else { return "there was no time left" }
    do {
        let process = try await start(run, report: report)
        while !process.isTerminated, kill(process.processIdentifier, 0) == 0 {
            if Date() > deadline {
                process.forceTerminate()
                return "the check version did not finish in time and was ended"
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        return nil
    } catch {
        return "the check version did not start: \(error.localizedDescription)"
    }
}

// macOS might never answer a start, and then nothing below would notice the time.
DispatchQueue.global().asyncAfter(deadline: .now() + limit + 10) {
    print("error: macOS did not answer in time, so the remaining checks did not run")
    NSWorkspace.shared.runningApplications.filter { $0.bundleURL == app }.forEach { $0.forceTerminate() }
    exit(1)
}

let installedBefore = installedApps()
var counts: [CheckResult: Int] = [:]

@MainActor
func show(_ result: CheckResult, _ check: String, _ reason: String) {
    counts[result, default: 0] += 1
    let label = result.rawValue.uppercased().padding(toLength: 8, withPad: " ", startingAt: 0)
    print("\(label) \(check)" + (reason.isEmpty ? "" : "\n         \(reason)"))
}

for run in CheckRun.allCases {
    let report = reports.appending(path: run.rawValue)
    try Data().write(to: report)
    let problem = await finish(run, report: report)
    let lines = try String(contentsOf: report, encoding: .utf8).split(separator: "\n")
        .map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
        .filter { $0.count == 3 }
    for check in run.checks {
        if let line = lines.first(where: { $0[1] == check.rawValue }), let result = CheckResult(rawValue: line[0]) {
            show(result, check.rawValue, line[2])
        } else {
            show(.notRun, check.rawValue, problem ?? "the check version ended without a result")
        }
    }
}
if !installedBefore.isEmpty {
    show(
        installedBefore.isSubset(of: installedApps()) ? .passed : .failed,
        "The installed app keeps running", ""
    )
}

print("\n\(counts[.passed] ?? 0) passed, \(counts[.failed] ?? 0) failed, \(counts[.notRun] ?? 0) not run")
exit(counts[.failed] == nil && counts[.notRun] == nil ? 0 : 1)
