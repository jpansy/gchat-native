import OSLog
import WebKit

/// Connects the page's Notification API to `SystemNotifier`.
///
/// WKWebView does not show web notifications: depending on the macOS version, its
/// Notification API is missing or denies every request. A user script replaces it
/// on the hosts that serve Google Chat.
@MainActor
final class NotificationBridge: NSObject {
    static let handlerName = "gchatNativeNotifications"

    private let logger = Logger(subsystem: AppInfo.logSubsystem, category: "notifications")
    private let notifier: SystemNotifier
    private let otherScripts: [WKUserScript]
    /// Called when macOS has accepted a notification of the page.
    var onShown: () -> Void = {}
    /// Whether the user wants to be notified about messages. Asked for each one.
    var showsMessages: () -> Bool = { true }
    private(set) var permission = WebNotificationPermission.default
    /// The frames that created notifications, needed to report a click.
    private var frames: [(identifier: String, frame: WKFrameInfo)] = []

    init(notifier: SystemNotifier, otherScripts: [WKUserScript] = []) {
        self.notifier = notifier
        self.otherScripts = otherScripts
    }

    func install(in controller: WKUserContentController) {
        controller.addScriptMessageHandler(self, contentWorld: .page, name: Self.handlerName)
        addUserScripts(to: controller)
    }

    /// Scripts can only be removed all at once, so the others are added again too.
    private func addUserScripts(to controller: WKUserContentController) {
        controller.removeAllUserScripts()
        controller.addUserScript(Self.makeUserScript(permission: permission))
        otherScripts.forEach(controller.addUserScript)
    }

    func refreshPermission(in controller: WKUserContentController) async {
        let current = await notifier.permission()
        guard current != permission else { return }
        permission = current
        logger.notice("Notification permission: \(current.rawValue, privacy: .public)")
        addUserScripts(to: controller)
    }

    static func makeUserScript(permission: WebNotificationPermission) -> WKUserScript {
        guard let url = Bundle.main.url(forResource: "WebNotification", withExtension: "js"),
              let template = try? String(contentsOf: url, encoding: .utf8)
        else {
            fatalError("WebNotification.js is missing from the app bundle")
        }
        let hosts = GoogleHosts.chat.sorted().map { "\"\($0)\"" }.joined(separator: ", ")
        let source = """
            (\(template.trimmingCharacters(in: .whitespacesAndNewlines)))\
            ("\(handlerName)", "\(permission.rawValue)", [\(hosts)]);
            """
        return WKUserScript(
            source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page
        )
    }

    func dispatchClick(_ identifier: String, in webView: WKWebView) {
        guard let index = frames.lastIndex(where: { $0.identifier == identifier }) else { return }
        let frame = frames.remove(at: index).frame
        webView.callAsyncJavaScript(
            "window.dispatchEvent(new CustomEvent(name, { detail: identifier }))",
            arguments: ["name": "\(Self.handlerName).click", "identifier": identifier],
            in: frame,
            in: .page
        ) { [logger] result in
            if case .failure = result {
                logger.error("The page could not be told about the click")
            }
        }
    }

    func handle(_ message: NotificationMessage, from frame: WKFrameInfo) async -> String? {
        switch message {
        case .requestPermission:
            return await notifier.requestPermission().rawValue
        case .show(let notification):
            // The page gets its usual answer, so Google Chat works as if it had been shown.
            guard showsMessages() else {
                logger.notice("Notification held back: only important notices are wanted")
                return nil
            }
            logger.notice("Google Chat requested a notification")
            remember(notification.identifier, frame: frame)
            if await notifier.show(notification) { onShown() }
        case .close(let identifier):
            frames.removeAll { $0.identifier == identifier }
            notifier.remove(identifier: identifier)
        case .used(let api):
            logger.notice("Page notification API: \(api.rawValue, privacy: .public)")
        }
        return nil
    }

    func removeAllNotifications() {
        frames.removeAll()
        notifier.removeAll()
    }

    private func remember(_ identifier: String, frame: WKFrameInfo) {
        frames.removeAll { $0.identifier == identifier }
        frames.append((identifier, frame))
        if frames.count > 200 {
            frames.removeFirst()
        }
    }
}

extension NotificationBridge: WKScriptMessageHandlerWithReply {
    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) async -> (Any?, String?) {
        let origin = message.frameInfo.securityOrigin
        guard GoogleHosts.mayNotify(scheme: origin.protocol, host: origin.host) else {
            return (nil, "Not allowed")
        }
        guard let parsed = NotificationMessage(body: message.body) else {
            return (nil, "Invalid message")
        }
        return (await handle(parsed, from: message.frameInfo), nil)
    }
}
