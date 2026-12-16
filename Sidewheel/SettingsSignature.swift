// Signs the saved settings, so Sidewheel can tell when something else has changed
// them.
//
// Any program running as the user can rewrite Sidewheel's preferences, even one
// with none of its permissions. A button set to a keyboard shortcut makes
// Sidewheel post that shortcut using its own Accessibility permission, so it only
// uses settings it wrote itself. The signature is an HMAC whose key is kept in the
// login keychain, where macOS lets only Sidewheel read it without asking the user.

import CryptoKit
import Foundation
import Security

enum SettingsSignature {
    enum KeyLookup {
        case found(SymmetricKey)
        case missing
        case failed(OSStatus)
    }

    private static var keyQuery: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: Bundle.main.bundleIdentifier ?? "Sidewheel",
            kSecAttrAccount: "Settings signing key",
        ]
    }

    static func lookUpKey() -> KeyLookup {
        var query = keyQuery
        query[kSecReturnData] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data, data.count == 32 else { return .failed(errSecDecode) }
            return .found(SymmetricKey(data: data))
        case errSecItemNotFound:
            return .missing
        default:
            return .failed(status)
        }
    }

    /// Makes a new key and stores it, replacing any old one
    static func createKey() -> Result<SymmetricKey, KeyError> {
        let key = SymmetricKey(size: .bits256)
        SecItemDelete(keyQuery as CFDictionary)
        var item = keyQuery
        item[kSecValueData] = key.withUnsafeBytes { Data($0) }
        item[kSecAttrLabel] = "Sidewheel settings signing key"
        let status = SecItemAdd(item as CFDictionary, nil)
        return status == errSecSuccess ? .success(key) : .failure(KeyError(status: status))
    }

    struct KeyError: Error {
        let status: OSStatus
    }

    static func sign(_ data: Data, with key: SymmetricKey) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: data, using: key))
    }

    static func isValid(_ signature: Data, for data: Data, with key: SymmetricKey) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(signature, authenticating: data, using: key)
    }
}
