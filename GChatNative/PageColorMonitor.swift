import AppKit
import WebKit

/// Watches the color at the top edge of the page, so that the title bar can match it.
///
/// It asks for whatever is at that place and knows nothing about the structure of the
/// page. A redesign by Google therefore changes the color, but does not break this.
@MainActor
final class PageColorMonitor: NSObject {
    private static let handlerName = "pageColor"
    /// Keeps the script and its message handler out of the page's reach.
    private static let world = WKContentWorld.world(name: "gchatNative")

    /// Nil if the color is not known.
    var onChange: (NSColor?) -> Void = { _ in }

    func install(in controller: WKUserContentController) {
        controller.add(self, contentWorld: Self.world, name: Self.handlerName)
    }

    /// Checks regularly, because a theme can change without any change to the elements,
    /// for example with the system setting or in the middle of an animation.
    static let userScript = WKUserScript(
        source: """
            (() => {
              const canvas = document.createElement("canvas");
              canvas.width = canvas.height = 1;
              const context = canvas.getContext("2d", { willReadFrequently: true });
              const background = (element) => getComputedStyle(element).backgroundColor;

              // Without a background of its own, a page is white, unless it supports a dark theme.
              const isWhiteByDefault = () =>
                getComputedStyle(document.documentElement).colorScheme === "normal"
                && !document.querySelector("meta[name='color-scheme']");

              // The colors at the top edge from back to front, or undefined before there is a page.
              const layers = () => {
                if (!document.body) return undefined;
                const elements = document.elementsFromPoint(innerWidth / 2, 0);
                if (elements.length === 0) return undefined;
                // The background of the body fills the whole page, even outside of the body.
                if (!elements.includes(document.body)) elements.push(document.body);
                const colors = elements.map(background).reverse();
                return isWhiteByDefault() ? ["white", ...colors] : colors;
              };

              const mix = (colors) => {
                context.clearRect(0, 0, 1, 1);
                for (const color of colors) {
                  context.fillStyle = color;
                  context.fillRect(0, 0, 1, 1);
                }
                const [red, green, blue, alpha] = context.getImageData(0, 0, 1, 1).data;
                return alpha === 255 ? [red, green, blue] : null;
              };

              let last;
              const report = () => {
                const colors = layers();
                // Mixing costs much more than comparing, and the colors rarely change.
                if (colors === undefined || colors.join() === last) return;
                last = colors.join();
                window.webkit.messageHandlers.\(handlerName).postMessage(mix(colors));
              };
              document.addEventListener("DOMContentLoaded", report);
              window.addEventListener("load", report);
              setInterval(report, 500);
            })();
            """,
        injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world
    )

    /// Expects red, green and blue from 0 to 255.
    static func color(from body: Any) -> NSColor? {
        guard let values = body as? [Double], values.count == 3,
              values.allSatisfy({ (0...255).contains($0) })
        else { return nil }
        return NSColor(srgbRed: values[0] / 255, green: values[1] / 255, blue: values[2] / 255, alpha: 1)
    }
}

extension PageColorMonitor: WKScriptMessageHandler {
    func userContentController(
        _ controller: WKUserContentController, didReceive message: WKScriptMessage
    ) {
        onChange(Self.color(from: message.body))
    }
}
