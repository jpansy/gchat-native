import AppKit
import OSLog
import ServiceManagement

/// Lets macOS open the app when the user logs in.
///
/// macOS keeps the setting, and the user can also change it in System Settings.
/// So it is always read from there and never stored in the app.
@MainActor
enum LoginItem {
    private static let logger = Logger(subsystem: AppInfo.logSubsystem, category: "launch")

    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static var statusText: String {
        switch SMAppService.mainApp.status {
        case .notRegistered: "not registered"
        case .enabled: "enabled"
        case .requiresApproval: "requires approval"
        case .notFound: "not found"
        @unknown default: "unknown"
        }
    }

    static func toggle() {
        let turnsOn = !isEnabled
        var failure: (any Error)?
        do {
            if turnsOn {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            failure = error
            let error = error as NSError
            logger.error("Login item error: \(error.domain, privacy: .public) \(error.code)")
        }
        logger.notice("""
            Login item turned \(turnsOn ? "on" : "off", privacy: .public), \
            status: \(statusText, privacy: .public)
            """)

        // Depending on the case, macOS also reports a missing approval as an error.
        if turnsOn, SMAppService.mainApp.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        } else if let failure {
            show(failure, turnsOn: turnsOn)
        }
    }

    private static func show(_ error: any Error, turnsOn: Bool) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = turnsOn
            ? "\(AppInfo.name) could not be set to open at login."
            : "\(AppInfo.name) could not be removed from the login items."
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}
