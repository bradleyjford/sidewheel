// Whether macOS gave Sidewheel its permission for every app, or only for some.

import ApplicationServices
import Foundation

extension ControlPermission {
    /// True if Sidewheel was added with Choose Apps instead of Override System Protections. The event tap can still
    /// be created then, and AXIsProcessTrusted() is true, but macOS drops the key presses Sidewheel posts.
    /// (CGPreflightPostEventAccess() also tells the two apart, but keeps its first answer until the app is reopened.)
    var isLimitedToChosenApps: Bool {
        guard canBeLimited, let allApps = Self.allAppsOption, AXIsProcessTrusted() else { return false }
        return !AXIsProcessTrustedWithOptions(allApps as CFDictionary)
    }

    /// Asks AXIsProcessTrustedWithOptions about all apps. These constants are new in macOS 27.3, so they're looked up
    /// by name: older SDKs don't have them.
    private static let allAppsOption: [String: String]? = {
        func constant(_ name: String) -> String? {
            dlsym(dlopen(nil, RTLD_NOW), name).map { $0.load(as: CFString.self) as String }
        }
        guard let key = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
            let allApps = constant("kAXTrustedCheckTargetAllApplications")
        else { return nil }
        return [key: allApps]
    }()
}
