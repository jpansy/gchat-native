import AppKit

// Only scripts/check-on-mac.sh starts this version, with the run and the report file.
let arguments = CommandLine.arguments
guard arguments.count >= 3, let run = CheckRun(rawValue: arguments[1]),
      let report = FileHandle(forWritingAtPath: arguments[2])
else {
    print("Start scripts/check-on-mac.sh instead.")
    exit(2)
}

let application = NSApplication.shared
let version = CheckVersion(run: run, report: report)
application.delegate = version.delegate
application.setActivationPolicy(.regular)
version.begin()
application.run()
