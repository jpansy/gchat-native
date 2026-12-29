import WebKit

/// Keeps the message that the user has just sent visible.
@MainActor
enum SentMessage {
    static let userScript: WKUserScript = {
        guard let url = Bundle.main.url(forResource: "SentMessage", withExtension: "js"),
              let function = try? String(contentsOf: url, encoding: .utf8)
        else {
            fatalError("SentMessage.js is missing from the app bundle")
        }
        let hosts = GoogleHosts.chat.sorted().map { "\"\($0)\"" }.joined(separator: ", ")
        return WKUserScript(
            source: "(\(function.trimmingCharacters(in: .whitespacesAndNewlines)))([\(hosts)]);",
            injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .world(name: "gchatNative")
        )
    }()
}
