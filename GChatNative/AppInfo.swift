import Foundation

enum AppInfo {
    static let name = "gchat-native"
    static let subtitle = "Native macOS wrapper for Google Chat"
    static let disclaimer = """
        Unofficial app. Not affiliated with or endorsed by Google. \
        Google Chat is a trademark of Google LLC.
        """
    /// The unit tests run inside the app.
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    /// Tests use another name, so that the log of the app shows only real use.
    static let logSubsystem = (Bundle.main.bundleIdentifier ?? name) + (isRunningTests ? ".tests" : "")
}
