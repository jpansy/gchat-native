import WebKit

/// Knows whether text is selected in Google Chat. The text itself is only read
/// when the user sends it.
@MainActor
final class TextSelection: NSObject {
    private static let handlerName = "selection"
    private static let world = WKContentWorld.world(name: "gchatNative")

    private(set) var exists = false
    private var frame: WKFrameInfo?

    func install(in controller: WKUserContentController) {
        controller.add(self, contentWorld: Self.world, name: Self.handlerName)
    }

    static let userScript = WKUserScript(
        source: """
            (() => {
              let last = false;
              document.addEventListener("selectionchange", () => {
                const selection = getSelection();
                const exists = !!selection && !selection.isCollapsed;
                if (exists === last) return;
                last = exists;
                window.webkit.messageHandlers.\(handlerName).postMessage(exists);
              });
            })();
            """,
        injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world
    )

    func reset() {
        exists = false
        frame = nil
    }

    func text(in webView: WKWebView) async -> String {
        let result = try? await webView.callAsyncJavaScript(
            "return getSelection()?.toString() ?? ''", in: frame, contentWorld: Self.world
        )
        return result as? String ?? ""
    }
}

extension TextSelection: WKScriptMessageHandler {
    func userContentController(
        _ controller: WKUserContentController, didReceive message: WKScriptMessage
    ) {
        guard GoogleHosts.isChat(message.webView?.url), let exists = message.body as? Bool else { return }
        if exists {
            frame = message.frameInfo
            self.exists = true
        } else if frame == nil || message.frameInfo.request.url == frame?.request.url {
            reset()
        }
    }
}
