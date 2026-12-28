// The Settings window: a sidebar of pages beside the page that's open.

import Cocoa
import Combine
import SwiftUI

/// A page of the Settings window
enum SettingsPage: Hashable {
    case general
    case buttons
    case pointer
    /// An app's own actions, by its bundle ID
    case app(String)
    case about
}

@MainActor
final class SettingsNavigation: ObservableObject {
    @Published var page = SettingsPage.buttons

    func removeApp(_ bundleID: String, from store: SettingsStore) {
        if page == .app(bundleID) { page = .buttons }
        store.settings.apps.removeAll { $0.bundleID == bundleID }
    }
}

/// AppKit's split view gives the sidebar the system's material, which is Liquid Glass from
/// macOS 26, and can keep it from collapsing. SwiftUI's NavigationSplitView can't.
@MainActor
final class SettingsViewController: NSSplitViewController, NSToolbarDelegate {
    private let store: SettingsStore
    private let navigation = SettingsNavigation()
    private var pageChanges: AnyCancellable?

    init(store: SettingsStore) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()

        let sidebar = NSSplitViewItem(sidebarWithViewController: host(SettingsSidebar()))
        sidebar.canCollapse = false
        sidebar.minimumThickness = 200
        sidebar.maximumThickness = 280
        addSplitViewItem(sidebar)

        let detail = NSSplitViewItem(viewController: host(SettingsDetail()))
        detail.minimumThickness = 500
        addSplitViewItem(detail)

        // The window shows this controller's title
        pageChanges = navigation.$page.sink { [weak self] page in
            guard let self else { return }
            self.title = self.name(of: page)
        }
    }

    func show(_ page: SettingsPage) {
        navigation.page = page
    }

    private func host(_ view: some View) -> NSViewController {
        let controller = NSHostingController(
            rootView: view.environmentObject(store).environmentObject(navigation))
        controller.sizingOptions = []  // the window sets the size, not the page
        return controller
    }

    private func name(of page: SettingsPage) -> String {
        switch page {
        case .general: return "General"
        case .buttons: return "Buttons"
        case .pointer: return "Pointer & Scrolling"
        case .about: return "About"
        case .app(let bundleID): return store.settings.apps.first { $0.bundleID == bundleID }?.name ?? "Buttons"
        }
    }

    // The toolbar has no buttons. It lines the title up with the page, beside a sidebar as tall as the window.
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.sidebarTrackingSeparator]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.sidebarTrackingSeparator]
    }
}

@MainActor
func makeSettingsWindow(store: SettingsStore) -> NSWindow {
    let controller = SettingsViewController(store: store)
    let window = NSWindow(contentViewController: controller)
    window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
    let toolbar = NSToolbar(identifier: "Settings")
    toolbar.delegate = controller
    toolbar.displayMode = .iconOnly
    window.toolbar = toolbar
    window.toolbarStyle = .unified
    window.isReleasedWhenClosed = false
    window.contentMinSize = NSSize(width: 720, height: 480)
    // Tall enough to show the Buttons page without scrolling, where the screen allows it
    let available = (NSScreen.main?.visibleFrame.height ?? 800) - 40
    window.setContentSize(NSSize(width: 860, height: min(800, available)))
    window.center()
    return window
}
