// What System Settings calls the permission that lets Sidewheel handle and post events.

import Foundation

struct ControlPermission: Equatable {
    /// The page's name in System Settings, under Privacy & Security
    let name: String
    /// What to do there, if macOS doesn't ask by itself
    let help: String?

    init(_ version: OperatingSystemVersion) {
        switch (version.majorVersion, version.minorVersion) {
        case (..<27, _):
            name = "Accessibility"
            help = nil
        case (27, ..<3):
            name = "Device Control and Data Access"
            help = nil
        default:
            name = "System & App Protection Override"
            help = "Click +, choose Sidewheel, then click Override System Protections (not Choose Apps)."
        }
    }

    static let current = ControlPermission(ProcessInfo.processInfo.operatingSystemVersion)
}
