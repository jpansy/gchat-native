import Foundation

extension UserDefaults {
    /// The tests run inside the app, so the standard settings are those of the real app.
    @MainActor static let tests: UserDefaults = {
        let name = "GChatNativeTests"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }()
}
