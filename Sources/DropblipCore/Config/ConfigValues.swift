import Foundation

/// Lenient readers for values that may come from YAML, JSON or a property list.
enum ConfigValues {
    static func isNull(_ value: Any?) -> Bool {
        value is NSNull
    }

    static func string(_ value: Any?) -> String? {
        switch value {
        case let s as String: return s
        case let n as NSNumber: return n.stringValue
        case let i as Int: return String(i)
        case let d as Double: return String(d)
        case let b as Bool: return b ? "1" : "0"
        default: return Localized.string(value)
        }
    }

    static func bool(_ value: Any?) -> Bool? {
        switch value {
        case let b as Bool: return b
        case let n as NSNumber: return n.boolValue
        case let i as Int: return i != 0
        case let s as String:
            switch s.lowercased() {
            case "true", "yes", "1", "on": return true
            case "false", "no", "0", "off": return false
            default: return nil
            }
        default: return nil
        }
    }

    static func int(_ value: Any?) -> Int? {
        switch value {
        case let i as Int: return i
        case let n as NSNumber: return n.intValue
        case let s as String: return Int(s)
        default: return nil
        }
    }

    /// A value that may be a single string or an array of strings.
    static func stringList(_ value: Any?) -> [String]? {
        if value == nil || isNull(value) { return nil }
        if let array = value as? [Any] { return array.compactMap { string($0) } }
        if let s = string(value) { return [s] }
        return nil
    }

    static func dict(_ value: Any?) -> [String: Any]? {
        value as? [String: Any]
    }

    static func dictList(_ value: Any?) -> [[String: Any]]? {
        if let array = value as? [Any] { return array.compactMap { $0 as? [String: Any] } }
        if let d = value as? [String: Any] { return [d] }
        return nil
    }

    /// Normalises step and requirement values: `Paste Result` → `paste-result`.
    static func normalizeToken(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespaces)
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "_", with: "-")
    }
}
