import WebKit

/// Knows which frames of Google Chat have selected text. The text itself is only
/// read when the user sends it.
@MainActor
final class TextSelection: NSObject {
    private static let handlerName = "selection"
    private static let world = WKContentWorld.world(name: "gchatNative")

    /// The most recently used frame is the last one.
    private var frames: [(id: String, frame: WKFrameInfo)] = []

    var exists: Bool { !frames.isEmpty }

    func install(in controller: WKUserContentController) {
        controller.add(self, contentWorld: Self.world, name: Self.handlerName)
    }

    static let userScript = WKUserScript(
        source: """
            (() => {
              const id = crypto.randomUUID();
              const post = (exists) =>
                window.webkit.messageHandlers.\(handlerName).postMessage({ id, exists });
              let last = false;
              document.addEventListener("selectionchange", () => {
                const selection = getSelection();
                const exists = !!selection && !selection.isCollapsed;
                if (exists === last) return;
                last = exists;
                post(exists);
              });
              addEventListener("pagehide", () => { if (last) post(false); });
            })();
            """,
        injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world
    )

    private static let reader: String = {
        guard let url = Bundle.main.url(forResource: "SelectionReader", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8)
        else {
            fatalError("SelectionReader.js is missing from the app bundle")
        }
        return source
    }()

    func reset() {
        frames.removeAll()
    }

    /// Returns the selection of the focused frame, or else the latest one.
    func read(in webView: WKWebView) async -> ChatSelection? {
        var latest: ChatSelection?
        for (_, frame) in frames.reversed() {
            let result = try? await webView.callAsyncJavaScript(
                Self.reader, in: frame, contentWorld: Self.world
            )
            guard let values = result as? [String: Any], let text = values["text"] as? String
            else { continue }
            let selection = ChatSelection(
                text: text,
                groupID: values["groupID"] as? String,
                threadID: values["threadID"] as? String,
                messageID: values["messageID"] as? String,
                spaceName: values["spaceName"] as? String,
                sender: values["sender"] as? String
            )
            if values["isFocused"] as? Bool == true { return selection }
            latest = latest ?? selection
        }
        return latest
    }
}

extension TextSelection: WKScriptMessageHandler {
    func userContentController(
        _ controller: WKUserContentController, didReceive message: WKScriptMessage
    ) {
        guard GoogleHosts.isChat(message.webView?.url),
              let body = message.body as? [String: Any],
              let id = body["id"] as? String, let exists = body["exists"] as? Bool
        else { return }
        frames.removeAll { $0.id == id }
        if exists {
            frames.append((id, message.frameInfo))
        }
    }
}
