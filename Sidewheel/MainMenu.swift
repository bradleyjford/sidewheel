// The menu bar shown while one of Sidewheel's windows is open, and what its menus share with
// the status item's menu.

import Cocoa

enum Links {
    static let repository = URL(string: "https://github.com/bradleyjford/sidewheel")!
    /// What Sidewheel can access, and what it does to limit that
    static let security = URL(
        string: "https://github.com/bradleyjford/sidewheel/blob/main/SECURITY.md#what-sidewheel-can-access")!
    static let latestRelease = URL(string: "https://github.com/bradleyjford/sidewheel/releases/latest")!
}

/// Gives the windows the usual shortcuts, such as ⌘W
@MainActor
func makeMainMenu(target: AppDelegate) -> NSMenu {
    func item(_ title: String, _ action: Selector, _ key: String = "", target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = target  // nil: whatever is in front
        return item
    }

    let appMenu = NSMenu(title: "Sidewheel")
    appMenu.addItem(item("About Sidewheel", #selector(AppDelegate.showAbout), target: target))
    appMenu.addItem(item("Check for Updates…", #selector(AppDelegate.checkForUpdates), target: target))
    appMenu.addItem(.separator())
    appMenu.addItem(item("Settings…", #selector(AppDelegate.openSettings), ",", target: target))
    appMenu.addItem(.separator())
    appMenu.addItem(item("Hide Sidewheel", #selector(NSApplication.hide(_:)), "h"))
    let hideOthers = item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h")
    hideOthers.keyEquivalentModifierMask = [.command, .option]
    appMenu.addItem(hideOthers)
    appMenu.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:))))
    appMenu.addItem(.separator())
    appMenu.addItem(item("Quit Sidewheel", #selector(NSApplication.terminate(_:)), "q"))

    let windowMenu = NSMenu(title: "Window")
    windowMenu.addItem(item("Close", #selector(NSWindow.performClose(_:)), "w"))
    windowMenu.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
    windowMenu.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
    windowMenu.addItem(.separator())
    windowMenu.addItem(item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))))
    NSApp.windowsMenu = windowMenu

    let mainMenu = NSMenu()
    for menu in [appMenu, windowMenu] {
        let holder = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        holder.submenu = menu
        mainMenu.addItem(holder)
    }
    return mainMenu
}
