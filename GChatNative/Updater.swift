import AppKit
import Sparkle

/// Checks for new versions through Sparkle.
@MainActor
final class Updater {
    private let controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil
    )

    /// Builds without a public key cannot verify updates, so they never look for any.
    private let isConfigured: Bool = {
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String
        return key?.isEmpty == false
    }()

    func start() {
        guard isConfigured else { return }
        controller.startUpdater()
    }

    func makeMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Check for Updates…", action: nil, keyEquivalent: "")
        if isConfigured {
            item.target = controller
            item.action = #selector(SPUStandardUpdaterController.checkForUpdates(_:))
        }
        return item
    }
}
