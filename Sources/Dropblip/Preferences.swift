import Foundation
import Security

/// App-wide settings in UserDefaults.
enum Preferences {
    private static let defaults = UserDefaults.standard

    static var isEnabled: Bool {
        get { defaults.object(forKey: "enabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "enabled") }
    }

    /// Apps where the popup never appears.
    static var excludedApps: [String] {
        get { defaults.stringArray(forKey: "excludedApps") ?? [] }
        set { defaults.set(newValue, forKey: "excludedApps") }
    }

    /// Apps where Dropblip may simulate ⌘C to read the selection when Accessibility can't.
    static var copyFallbackApps: [String] {
        get { defaults.stringArray(forKey: "copyFallbackApps") ?? ["com.apple.Terminal", "com.googlecode.iterm2", "com.microsoft.VSCode"] }
        set { defaults.set(newValue, forKey: "copyFallbackApps") }
    }

    /// Identifiers of disabled extensions (built-ins included).
    static var disabledExtensions: Set<String> {
        get { Set(defaults.stringArray(forKey: "disabledExtensions") ?? []) }
        set { defaults.set(Array(newValue).sorted(), forKey: "disabledExtensions") }
    }

    /// Extension order in the popup, by identifier. Unlisted ones go at the end.
    static var extensionOrder: [String] {
        get { defaults.stringArray(forKey: "extensionOrder") ?? [] }
        set { defaults.set(newValue, forKey: "extensionOrder") }
    }

    /// Extensions whose shell/AppleScript actions the user approved at install time.
    static var trustedExtensions: Set<String> {
        get { Set(defaults.stringArray(forKey: "trustedExtensions") ?? []) }
        set { defaults.set(Array(newValue).sorted(), forKey: "trustedExtensions") }
    }

    static func optionValue(extension ext: String, option: String) -> String? {
        defaults.string(forKey: "option.\(ext).\(option)")
    }

    static func setOptionValue(_ value: String?, extension ext: String, option: String) {
        defaults.set(value, forKey: "option.\(ext).\(option)")
    }
}

/// Secret options live in the login Keychain.
enum Keychain {
    private static let service = "Dropblip"

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ value: String?, for account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
}
