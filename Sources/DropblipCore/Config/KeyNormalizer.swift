import Foundation

/// PopClip config keys are case and separator insensitive (`Shell Script File`,
/// `shellScriptFile` and `shell_script_file` are the same key), a leading
/// `extension` or `option` word is dropped, and some legacy names are aliased.
/// `KeyNormalizer` turns any spelling into one canonical lowercase form, such as
/// `shellscriptfile`.
public enum KeyNormalizer {
    /// Legacy names, after separator removal, mapped to their current canonical form.
    static let aliases: [String: String] = [
        "params": "parameters",
        "passhtml": "capturehtml",
        "requiredosversion": "macosversion",
        "requiredsoftwareversion": "popclipversion",
        "imagefile": "icon",
        "blockedapps": "excludedapps",
        "regularexpression": "regex",
        "scriptinterpreter": "interpreter",
        "apps": "app",
        "longname": "name",
        "javascriptfile": "javascriptfile",
        "applescript": "applescript",
    ]

    public static func normalize(_ key: String) -> String {
        var words = splitWords(key)
        if words.count > 1, let first = words.first, first == "extension" || first == "option" {
            words.removeFirst()
        }
        let joined = words.joined()
        return aliases[joined] ?? joined
    }

    /// Splits on spaces, underscores, hyphens and camelCase boundaries, lowercasing each word.
    static func splitWords(_ key: String) -> [String] {
        var words: [String] = []
        var current = ""
        var previousWasLower = false
        for ch in key {
            if ch == " " || ch == "_" || ch == "-" || ch == "." {
                if !current.isEmpty { words.append(current) }
                current = ""
                previousWasLower = false
                continue
            }
            if ch.isUppercase && previousWasLower && !current.isEmpty {
                words.append(current)
                current = ""
            }
            current.append(Character(ch.lowercased()))
            previousWasLower = ch.isLowercase || ch.isNumber
        }
        if !current.isEmpty { words.append(current) }
        return words
    }

    /// Recursively normalises every dictionary key in a parsed config tree.
    /// Dictionaries that look like localised strings (`en`, `fr`, `zh-Hans`, …) are left alone.
    public static func normalizeTree(_ value: Any) -> Any {
        if let dict = value as? [String: Any] {
            if Localized.isLocalizedDictionary(dict) { return dict }
            var out: [String: Any] = [:]
            for (k, v) in dict {
                out[normalize(k)] = normalizeTree(v)
            }
            return out
        }
        if let array = value as? [Any] {
            return array.map(normalizeTree)
        }
        return value
    }
}

/// Handles PopClip's localisable strings: either a plain string or a dictionary of language codes.
public enum Localized {
    static let languageCodes: Set<String> = [
        "en", "ca", "cs", "da", "de", "el", "es", "fi", "fr", "hu", "it", "ja", "ko", "nl", "no",
        "pl", "pt", "pt-br", "pt-pt", "ru", "sk", "sv", "tr", "uk", "vi", "zh", "zh-hans", "zh-hant",
    ]

    static func isLocalizedDictionary(_ dict: [String: Any]) -> Bool {
        guard !dict.isEmpty, dict["en"] != nil || dict["EN"] != nil else { return false }
        return dict.allSatisfy { key, value in
            value is String && languageCodes.contains(key.lowercased().replacingOccurrences(of: "_", with: "-"))
        }
    }

    /// Picks the best string for the user's preferred languages, falling back to English.
    public static func string(_ value: Any?, preferred: [String] = Locale.preferredLanguages) -> String? {
        if let s = value as? String { return s }
        guard let dict = value as? [String: Any] else { return nil }
        var lowered: [String: String] = [:]
        for (k, v) in dict { if let s = v as? String { lowered[k.lowercased().replacingOccurrences(of: "_", with: "-")] = s } }
        for lang in preferred {
            let l = lang.lowercased()
            if let s = lowered[l] { return s }
            if let base = l.split(separator: "-").first, let s = lowered[String(base)] { return s }
        }
        return lowered["en"] ?? lowered.values.first
    }
}
