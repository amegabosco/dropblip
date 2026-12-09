import Foundation

/// What we know about the current selection when deciding which actions to show.
public struct SelectionContext: Sendable {
    public var text: String
    public var appBundleIdentifier: String?
    public var appName: String?
    public var canCut: Bool
    public var canPaste: Bool
    public var hasFormatting: Bool
    public var browserURL: String?
    public var browserTitle: String?

    public init(text: String, appBundleIdentifier: String? = nil, appName: String? = nil,
                canCut: Bool = false, canPaste: Bool = false, hasFormatting: Bool = false,
                browserURL: String? = nil, browserTitle: String? = nil) {
        self.text = text
        self.appBundleIdentifier = appBundleIdentifier
        self.appName = appName
        self.canCut = canCut
        self.canPaste = canPaste
        self.hasFormatting = hasFormatting
        self.browserURL = browserURL
        self.browserTitle = browserTitle
    }
}

/// The result of matching one action against a selection.
public struct MatchedInput: Sendable, Equatable {
    /// The selection, possibly narrowed by requirements (`url`, `email`, `path`) and then by the regex.
    public var text: String
    /// The full selection before narrowing.
    public var fullText: String
    public var urls: [String]
    /// Capture groups of the regex match, if any. Index 0 is the whole match.
    public var regexGroups: [String]
}

public enum Requirement {
    static let known: Set<String> = [
        "text", "copy", "cut", "paste", "formatting", "url", "urls", "isurl", "email", "emails", "path",
    ]

    /// Lowercases and maps legacy names, keeping the case of `option-<id>=<value>` intact.
    public static func normalize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespaces)
        var negated = false
        if s.hasPrefix("!") { negated = true; s.removeFirst() }
        if s.lowercased().hasPrefix("option-") {
            s = "option-" + s.dropFirst("option-".count)
        } else {
            s = ConfigValues.normalizeToken(s)
            switch s {
            case "httpurl": s = "url"
            case "httpurls": s = "urls"
            default: break
            }
        }
        return (negated ? "!" : "") + s
    }

    public static func isKnown(_ requirement: String) -> Bool {
        let r = requirement.hasPrefix("!") ? String(requirement.dropFirst()) : requirement
        return known.contains(r) || r.hasPrefix("option-")
    }
}

public enum ActionMatcher {
    /// Decides whether an action should appear, and what text it receives.
    /// - Parameters:
    ///   - options: the extension's current option values, as strings (`1`/`0` for booleans).
    ///   - fileExists: injectable for tests.
    public static func match(_ action: ActionSpec, context: SelectionContext, options: [String: String] = [:],
                             fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> MatchedInput? {
        if !action.requiredApps.isEmpty {
            guard let app = context.appBundleIdentifier, action.requiredApps.contains(app) else { return nil }
        }
        if let app = context.appBundleIdentifier, action.excludedApps.contains(app) { return nil }

        var text = context.text
        let urls = TextDetectors.urls(in: context.text)

        for raw in action.requirements {
            let negated = raw.hasPrefix("!")
            let req = negated ? String(raw.dropFirst()) : raw
            var satisfied: Bool
            var narrowed: String?
            switch req {
            case "text", "copy":
                satisfied = !context.text.isEmpty
            case "cut":
                satisfied = !context.text.isEmpty && context.canCut
            case "paste":
                satisfied = context.canPaste
            case "formatting":
                satisfied = context.hasFormatting
            case "url":
                satisfied = urls.count == 1
                narrowed = urls.first
            case "urls":
                satisfied = !urls.isEmpty
            case "isurl":
                let trimmed = context.text.trimmingCharacters(in: .whitespacesAndNewlines)
                satisfied = urls.count == 1 && urls[0] == trimmed
                narrowed = trimmed
            case "email":
                let emails = TextDetectors.emails(in: context.text)
                satisfied = emails.count == 1
                narrowed = emails.first
            case "emails":
                satisfied = !TextDetectors.emails(in: context.text).isEmpty
            case "path":
                if let path = TextDetectors.path(from: context.text), fileExists(path) {
                    satisfied = true
                    narrowed = path
                } else {
                    satisfied = false
                }
            default:
                if req.hasPrefix("option-") {
                    let body = req.dropFirst("option-".count)
                    let parts = body.split(separator: "=", maxSplits: 1).map(String.init)
                    let id = parts[0]
                    let expected = parts.count > 1 ? parts[1] : "1"
                    satisfied = options[id] == expected
                } else {
                    satisfied = false
                }
            }
            if negated {
                if satisfied { return nil }
            } else {
                if !satisfied { return nil }
                if let narrowed { text = narrowed }
            }
        }

        var groups: [String] = []
        if let pattern = action.regex {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            let ns = text as NSString
            guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
            for i in 0..<m.numberOfRanges {
                let r = m.range(at: i)
                groups.append(r.location == NSNotFound ? "" : ns.substring(with: r))
            }
            text = groups[0]
        }
        return MatchedInput(text: text, fullText: context.text, urls: urls, regexGroups: groups)
    }
}

public enum TextDetectors {
    static let urlRegex = try! NSRegularExpression(pattern: #"https?://[^\s<>"'`]+"#, options: [.caseInsensitive])
    static let emailRegex = try! NSRegularExpression(
        pattern: #"[A-Z0-9._%+\-]+@[A-Z0-9.\-]+\.[A-Z]{2,}"#, options: [.caseInsensitive])

    public static func urls(in text: String) -> [String] {
        let ns = text as NSString
        return urlRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            trimTrailingPunctuation(ns.substring(with: m.range))
        }
    }

    public static func emails(in text: String) -> [String] {
        let ns = text as NSString
        return emailRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    /// Strips punctuation that usually ends a sentence rather than a URL, keeping balanced brackets.
    static func trimTrailingPunctuation(_ url: String) -> String {
        var s = url
        while let last = s.last {
            if ".,;:!?".contains(last) {
                s.removeLast()
            } else if last == ")" && s.filter({ $0 == "(" }).count < s.filter({ $0 == ")" }).count {
                s.removeLast()
            } else if last == "]" && s.filter({ $0 == "[" }).count < s.filter({ $0 == "]" }).count {
                s.removeLast()
            } else {
                break
            }
        }
        return s
    }

    /// Turns a selection into a standardised absolute path if it looks like one:
    /// `/abs/path`, `~/path`, or a `file://` URL. Surrounding quotes and whitespace are removed.
    public static func path(from text: String, home: String = NSHomeDirectory()) -> String? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.contains("\n") { return nil }
        if s.count >= 2, let f = s.first, let l = s.last, (f == "\"" && l == "\"") || (f == "'" && l == "'") {
            s = String(s.dropFirst().dropLast())
        }
        if s.lowercased().hasPrefix("file://"), let url = URL(string: s), url.isFileURL {
            s = url.path
        }
        // Paths copied from a shell often escape spaces.
        s = s.replacingOccurrences(of: "\\ ", with: " ")
        if s == "~" {
            s = home
        } else if s.hasPrefix("~/") {
            s = home + String(s.dropFirst(1))
        }
        guard s.hasPrefix("/") else { return nil }
        return (s as NSString).standardizingPath
    }
}
