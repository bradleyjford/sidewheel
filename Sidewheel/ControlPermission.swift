// What System Settings calls the permission that lets Sidewheel handle and post events.

import Foundation

struct ControlPermission: Equatable {
    /// The page's name in System Settings, under Privacy & Security
    let name: String
    /// Whether it can be given for chosen apps only (see isLimitedToChosenApps). macOS then doesn't ask for it
    /// either: the app has to be added by hand.
    let canBeLimited: Bool

    init(_ version: OperatingSystemVersion) {
        switch (version.majorVersion, version.minorVersion) {
        case (..<27, _):
            name = "Accessibility"
            canBeLimited = false
        case (27, ..<3):
            name = "Device Control and Data Access"
            canBeLimited = false
        default:
            name = "System & App Protection Override"
            canBeLimited = true
        }
    }

    /// How to give it, in Markdown. `limited`: Sidewheel was added for chosen apps only.
    func steps(limited: Bool) -> [String] {
        let open = "Click **Open System Settings** below."
        guard canBeLimited else {
            return [open, "Turn on **Sidewheel** under \(name), and confirm with Touch ID or your password."]
        }
        let remove = limited ? ["Select **Sidewheel** in the list and click **−**."] : []
        return [open] + remove + [
            "Click **+** and choose Sidewheel from Applications.",
            "Click **Override System Protections**, not **Choose Apps**.",
            "Read each warning and click **OK** beside it.",
            "Click **Allow \(name)**, and confirm with Touch ID or your password.",
        ]
    }

    static let current = ControlPermission(ProcessInfo.processInfo.operatingSystemVersion)
}
