// Loads and saves the settings, and tells the app when they change.

import Combine
import CryptoKit
import Foundation

@MainActor
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()
    private static let key = "Settings"
    private static let signatureKey = "SettingsSignature"

    @Published var settings: Settings {
        didSet {
            guard settings != oldValue else { return }
            save()
            onChange?(oldValue, settings)
        }
    }
    var onChange: ((Settings, Settings) -> Void)?

    /// Set by the app: whether the gesture button could be taken over
    @Published var gestureButtonStatus = "Not connected"

    /// Why the saved settings weren't used, if they weren't, for the app to tell the user
    private(set) var loadProblem: (title: String, detail: String)?

    /// Nil when the keychain couldn't be used. Settings are then not saved.
    private let signingKey: SymmetricKey?

    private init() {
        let defaults = UserDefaults.standard
        let saved = defaults.data(forKey: Self.key)
        let changedElsewhere = (
            title: "LogiMouse's settings were reset",
            detail: "Its saved settings were changed by something other than LogiMouse, so it "
                + "didn't use them. Choose Settings… from the menu bar icon to set it up again."
        )
        var key: SymmetricKey?
        var problem: (title: String, detail: String)?
        var loaded: Settings?

        switch SettingsSignature.lookUpKey() {
        case .found(let k):
            key = k
            if let saved {
                if let signature = defaults.data(forKey: Self.signatureKey),
                    SettingsSignature.isValid(signature, for: saved, with: k)
                {
                    loaded = try? JSONDecoder().decode(Settings.self, from: saved)
                } else {
                    problem = changedElsewhere
                }
            }
        case .missing:
            switch SettingsSignature.createKey() {
            case .success(let k):
                key = k
                // Settings without a key were saved, or the key removed, by something else
                if saved != nil { problem = changedElsewhere }
            case .failure(let error):
                problem = (
                    title: "LogiMouse can't save its settings",
                    detail: "It couldn't add its key to your keychain (error \(error.status)), so it's using "
                        + "its default settings, and changes won't be kept after it quits."
                )
            }
        case .failed(let status):
            problem = (
                title: "LogiMouse can't read its settings",
                detail: "It couldn't read its key from your keychain (error \(status)), so it's using its "
                    + "default settings until it's next opened, and changes won't be kept."
            )
        }

        signingKey = key
        loadProblem = problem
        settings = (loaded ?? Self.initialSettings()).validated()
        // Replace settings that can't be trusted, so the user is only told once
        if saved != nil, loaded == nil, key != nil { save() }
    }

    private static func initialSettings() -> Settings {
        var s = Settings.initial
        // Start from the system's current tracking speed
        let scaling = UserDefaults.standard.double(forKey: "com.apple.mouse.scaling")
        if scaling > 0 { s.pointer.speed = scaling }
        return s
    }

    private func save() {
        guard let signingKey, let data = try? JSONEncoder().encode(settings) else { return }
        UserDefaults.standard.set(data, forKey: Self.key)
        UserDefaults.standard.set(SettingsSignature.sign(data, with: signingKey), forKey: Self.signatureKey)
    }
}
