import WebKit

/// Adds the app's own commands to the context menu of selected text.
final class ChatWebView: WKWebView {
    var onSendToThings: (() -> Void)?

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        addSendToThings(to: menu)
    }

    func addSendToThings(to menu: NSMenu) {
        // WebKit offers Copy only if text is selected.
        let copy = NSUserInterfaceItemIdentifier("WKMenuItemIdentifierCopy")
        guard onSendToThings != nil,
              let index = menu.items.firstIndex(where: { $0.identifier == copy })
        else { return }
        let item = NSMenuItem(
            title: "Add Selection to Things", action: #selector(sendToThingsFromMenu), keyEquivalent: ""
        )
        item.target = self
        menu.insertItem(item, at: index + 1)
    }

    @objc private func sendToThingsFromMenu(_ sender: Any?) {
        onSendToThings?()
    }
}
