import Foundation

/// Builds PopClip's script variables (`POPCLIP_TEXT`, `POPCLIP_OPTION_FOO`, …) and fills
/// `{popclip …}` placeholders in URLs and AppleScript.
public struct ScriptVariables: Sendable {
    public private(set) var values: [String: String] = [:]

    public init(input: MatchedInput, context: SelectionContext, extensionIdentifier: String,
                actionIdentifier: String?, options: [String: String], modifierFlags: UInt = 0,
                html: String? = nil, markdown: String? = nil) {
        values["POPCLIP_TEXT"] = input.text
        values["POPCLIP_FULL_TEXT"] = input.fullText
        values["POPCLIP_URLENCODED_TEXT"] = Self.urlEncode(input.text)
        values["POPCLIP_URLS"] = input.urls.joined(separator: "\n")
        values["POPCLIP_MODIFIER_FLAGS"] = String(modifierFlags)
        values["POPCLIP_BUNDLE_IDENTIFIER"] = context.appBundleIdentifier ?? ""
        values["POPCLIP_APP_NAME"] = context.appName ?? ""
        values["POPCLIP_BROWSER_URL"] = context.browserURL ?? ""
        values["POPCLIP_BROWSER_TITLE"] = context.browserTitle ?? ""
        values["POPCLIP_EXTENSION_IDENTIFIER"] = extensionIdentifier
        values["POPCLIP_ACTION_IDENTIFIER"] = actionIdentifier ?? ""
        values["POPCLIP_HTML"] = html ?? ""
        values["POPCLIP_RAW_HTML"] = html ?? ""
        values["POPCLIP_MARKDOWN"] = markdown ?? ""
        for (i, group) in input.regexGroups.enumerated() where i > 0 {
            values["POPCLIP_REGEX_GROUP_\(i)"] = group
        }
        for (id, value) in options {
            values["POPCLIP_OPTION_" + Self.envName(id)] = value
        }
    }

    /// `option foo` → `OPTION_FOO`; `urlencoded text` → `URLENCODED_TEXT`.
    static func envName(_ s: String) -> String {
        s.uppercased().map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined()
    }

    /// Looks up a placeholder name such as `text`, `urlencoded text` or `option apikey`.
    public func value(forPlaceholder name: String) -> String? {
        values["POPCLIP_" + Self.envName(name.trimmingCharacters(in: .whitespaces))]
    }

    static let placeholderRegex = try! NSRegularExpression(pattern: #"\{popclip\s+([^}]+)\}"#, options: [.caseInsensitive])

    /// Replaces each `{popclip name}` with `transform(value)`. Unknown names become empty strings.
    public func fill(_ template: String, transform: (String) -> String) -> String {
        let ns = template as NSString
        var result = ""
        var last = 0
        for m in Self.placeholderRegex.matches(in: template, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let name = ns.substring(with: m.range(at: 1))
            result += transform(value(forPlaceholder: name) ?? "")
            last = m.range.location + m.range.length
        }
        result += ns.substring(from: last)
        return result
    }

    // MARK: - URL actions

    /// Builds the URL for a URL action: `***` and `{popclip text}` become the encoded selection.
    public func urlString(template: String, cleanQuery: Bool, spacesAsPlus: Bool, quoteText: Bool = false) -> String {
        var text = values["POPCLIP_TEXT"] ?? ""
        if cleanQuery {
            text = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        }
        if quoteText { text = "\"\(text)\"" }
        let encode: (String) -> String = { s in
            let e = Self.urlEncode(s)
            return spacesAsPlus ? e.replacingOccurrences(of: "%20", with: "+") : e
        }
        var t = template.replacingOccurrences(of: "***", with: encode(text))
        var copy = self
        copy.values["POPCLIP_TEXT"] = text
        t = copy.fill(t, transform: encode)
        return t
    }

    public static func urlEncode(_ s: String) -> String {
        // RFC 3986 unreserved characters only (ASCII), so non-ASCII text is always encoded.
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    // MARK: - AppleScript

    /// Escapes a value for use inside an AppleScript string literal.
    public static func appleScriptEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// Value for an `appleScriptCall` parameter name such as `text`, `popclip text` or `option_foo`.
    public func value(forParameter name: String) -> String {
        var n = name.trimmingCharacters(in: .whitespaces)
        if n.lowercased().hasPrefix("popclip ") { n = String(n.dropFirst("popclip ".count)) }
        if n.uppercased().hasPrefix("POPCLIP_") { return values[n.uppercased()] ?? "" }
        return value(forPlaceholder: n) ?? ""
    }
}
