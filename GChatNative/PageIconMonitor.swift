import OSLog
import WebKit

/// What the page icon of Google Chat says about messages.
enum UnreadState: Equatable {
    case unread, none, disconnected, unknown

    var isConnected: Bool { self == .unread || self == .none }

    /// Google Chat replaces its page icon to show its state.
    init(iconAddress: String) {
        let name = iconAddress.split(separator: "/").last ?? ""
        if name.contains("favicon_no_dot") {
            self = .none
        } else if name.contains("favicon_dot") {
            self = .unread
        } else if name.contains("favicon_gray") {
            self = .disconnected
        } else {
            self = .unknown
        }
    }
}

/// Watches the page icon, the only place where Google Chat shows its state.
@MainActor
final class PageIconMonitor: NSObject {
    private static let handlerName = "pageIcon"
    /// Keeps the script and its message handler out of the page's reach.
    private static let world = WKContentWorld.world(name: "gchatNative")

    private let logger = Logger(subsystem: AppInfo.logSubsystem, category: "unread")
    var onChange: (UnreadState) -> Void = { _ in }
    /// Called when Google Chat shows an icon that the app does not know.
    var onUnknownIcon: () -> Void = {}
    private var state = UnreadState.unknown

    func install(in controller: WKUserContentController) {
        controller.add(self, contentWorld: Self.world, name: Self.handlerName)
    }

    /// Google Chat changes the first icon link and leaves the others as they are.
    static let userScript = WKUserScript(
        source: """
            (() => {
              let last = null;
              const report = () => {
                const address = document.head?.querySelector("link[rel~='icon']")?.href ?? null;
                if (address === null || address === last) return;
                last = address;
                window.webkit.messageHandlers.\(handlerName).postMessage(address);
              };
              new MutationObserver(report).observe(document, {
                subtree: true, childList: true, attributes: true, attributeFilter: ["href", "rel"],
              });
              report();
            })();
            """,
        injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world
    )

    /// Call this when the window shows a new page.
    func reset() {
        update(.unknown)
    }

    private func update(_ newState: UnreadState) {
        guard newState != state else { return }
        state = newState
        switch newState {
        case .unread: logger.notice("Google Chat shows its dot")
        case .none: logger.notice("Google Chat shows no dot")
        case .disconnected: logger.notice("Google Chat is disconnected")
        case .unknown: logger.notice("Unread state is unknown")
        }
        onChange(newState)
    }
}

extension PageIconMonitor: WKScriptMessageHandler {
    func userContentController(
        _ controller: WKUserContentController, didReceive message: WKScriptMessage
    ) {
        // Sign-in pages have icons too.
        guard GoogleHosts.isChat(message.frameInfo.request.url),
              let address = message.body as? String
        else { return }
        let state = UnreadState(iconAddress: address)
        if state == .unknown { onUnknownIcon() }
        update(state)
    }
}
