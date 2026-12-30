import AppKit

@MainActor
enum MainMenu {
    static func make(target: AppDelegate, updateItem: NSMenuItem) -> NSMenu {
        let main = NSMenu()

        add(to: main, title: AppInfo.name) { menu in
            menu.addItem(item("About \(AppInfo.name)", #selector(AppDelegate.showAbout), target: target))
            menu.addItem(updateItem)
            menu.addItem(.separator())
            menu.addItem(item("Open at Login", #selector(AppDelegate.toggleOpenAtLogin), target: target))
            menu.addItem(notifyAboutItem(target: target))
            menu.addItem(.separator())
            menu.addItem(item("Sign Out…", #selector(AppDelegate.signOut), target: target))
            menu.addItem(.separator())
            menu.addItem(item("Hide \(AppInfo.name)", #selector(NSApplication.hide), "h"))
            let hideOthers = item("Hide Others", #selector(NSApplication.hideOtherApplications), "h")
            hideOthers.keyEquivalentModifierMask = [.command, .option]
            menu.addItem(hideOthers)
            menu.addItem(item("Show All", #selector(NSApplication.unhideAllApplications)))
            menu.addItem(.separator())
            menu.addItem(item("Quit \(AppInfo.name)", #selector(NSApplication.terminate), "q"))
        }

        add(to: main, title: "File") { menu in
            menu.addItem(item("Close Window", #selector(NSWindow.performClose), "w"))
        }

        add(to: main, title: "Edit") { menu in
            menu.addItem(item("Undo", Selector(("undo:")), "z"))
            menu.addItem(item("Redo", Selector(("redo:")), "Z"))
            menu.addItem(.separator())
            menu.addItem(item("Cut", #selector(NSText.cut), "x"))
            menu.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
            menu.addItem(item("Paste", #selector(NSText.paste), "v"))
            menu.addItem(item("Select All", #selector(NSText.selectAll), "a"))
            menu.addItem(.separator())
            let send = item(
                "Add Selection to Things", #selector(AppDelegate.sendToThings), "t", target: target
            )
            send.keyEquivalentModifierMask = [.command, .shift]
            menu.addItem(send)
        }

        add(to: main, title: "View") { menu in
            menu.addItem(item("Reload", #selector(AppDelegate.reloadChat), "r", target: target))
        }

        NSApp.windowsMenu = add(to: main, title: "Window") { menu in
            menu.addItem(item("Minimize", #selector(NSWindow.performMiniaturize), "m"))
            menu.addItem(item("Zoom", #selector(NSWindow.performZoom)))
            menu.addItem(.separator())
            menu.addItem(item("Show Chat", #selector(AppDelegate.showChatWindow), "0", target: target))
        }

        NSApp.helpMenu = add(to: main, title: "Help") { menu in
            menu.addItem(item(
                "Send Test Notification", #selector(AppDelegate.sendTestNotification), target: target
            ))
        }

        return main
    }

    static func notifyAboutItem(target: AppDelegate) -> NSMenuItem {
        let holder = NSMenuItem(title: "Notify About", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: holder.title)
        for choice in NotificationChoice.allCases {
            let choose = item(choice.title, #selector(AppDelegate.chooseNotifications), target: target)
            choose.representedObject = choice
            submenu.addItem(choose)
        }
        holder.submenu = submenu
        return holder
    }

    @discardableResult
    private static func add(to main: NSMenu, title: String, fill: (NSMenu) -> Void) -> NSMenu {
        let submenu = NSMenu(title: title)
        fill(submenu)
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        holder.submenu = submenu
        main.addItem(holder)
        return submenu
    }

    /// Items without a target go to the first responder.
    private static func item(
        _ title: String, _ action: Selector, _ key: String = "", target: AnyObject? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = target
        return item
    }
}
