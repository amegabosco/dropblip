import Foundation
import Yams

/// Parses PopClip snippets.
///
/// A config snippet is plain YAML whose first line is the `#popclip` marker (a YAML comment):
///
///     #popclip
///     name: Search Wikipedia
///     url: https://en.wikipedia.org/wiki/Special:Search?search=***
///
/// A code snippet has a YAML header in comment lines starting at the marker, then the script:
///
///     # #popclip
///     # name: Say
///     # interpreter: zsh
///     say $POPCLIP_TEXT
public struct Snippet {
    public enum Language: Equatable {
        case javaScript, typeScript, appleScript
        case shell(interpreter: String?)
        case unknown
    }

    /// The parsed YAML header (keys not yet normalised).
    public var header: [String: Any]
    /// The script after the header, or nil for config snippets.
    public var body: String?
    /// The comment prefix of the header (`//`, `--`, `#`), or empty for config snippets.
    public var commentPrefix: String
    /// Interpreter from a `#!` line before the marker.
    public var shebang: String?

    public func language(header normalized: [String: Any]) -> Language {
        if let lang = ConfigValues.string(normalized["language"])?.lowercased() {
            switch lang {
            case "javascript", "js": return .javaScript
            case "typescript", "ts": return .typeScript
            case "applescript": return .appleScript
            case "shell", "sh", "bash", "zsh": return .shell(interpreter: lang == "shell" ? nil : lang)
            default: break
            }
        }
        if normalized["interpreter"] != nil { return .shell(interpreter: nil) }
        if let shebang { return .shell(interpreter: shebang) }
        switch commentPrefix {
        case "//": return .typeScript
        case "--": return .appleScript
        default: return .unknown
        }
    }
}

public enum SnippetParser {
    public enum ParseError: Error, CustomStringConvertible {
        case noMarker
        case badHeader(String)
        public var description: String {
            switch self {
            case .noMarker: return "Not a snippet: no #popclip marker"
            case .badHeader(let why): return "Snippet header is not valid YAML: \(why)"
            }
        }
    }

    static let markerPattern = try! NSRegularExpression(pattern: #"^(\S*?)\s*#\s?popclip\b(.*)$"#, options: [.caseInsensitive])

    /// True if the text looks like a snippet (used to offer "Install Extension" on a selection).
    public static func isSnippet(_ text: String) -> Bool {
        (try? parse(text)) != nil
    }

    public static func parse(_ text: String) throws -> Snippet {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var index = 0
        var shebang: String?
        // Skip leading blank lines.
        while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces).isEmpty { index += 1 }
        if index < lines.count, lines[index].hasPrefix("#!") {
            shebang = String(lines[index].dropFirst(2)).trimmingCharacters(in: .whitespaces)
            index += 1
        }
        guard index < lines.count else { throw ParseError.noMarker }
        let markerLine = lines[index]
        let ns = markerLine as NSString
        guard let match = markerPattern.firstMatch(in: markerLine, range: NSRange(location: 0, length: ns.length)) else {
            throw ParseError.noMarker
        }
        let prefix = ns.substring(with: match.range(at: 1))
        let trailing = ns.substring(with: match.range(at: 2))

        if prefix.isEmpty {
            // Config snippet: the whole text is YAML.
            let yamlText = lines[index...].joined(separator: "\n")
            return Snippet(header: try parseHeader(yamlText), body: nil, commentPrefix: "", shebang: shebang)
        }

        var headerLines: [String] = []
        if !trailing.trimmingCharacters(in: .whitespaces).isEmpty {
            headerLines.append(trailing.trimmingCharacters(in: .whitespaces))
        }
        index += 1
        while index < lines.count, lines[index].hasPrefix(prefix) {
            var line = String(lines[index].dropFirst(prefix.count))
            if line.hasPrefix(" ") { line.removeFirst() }
            headerLines.append(line)
            index += 1
        }
        let body = index < lines.count ? lines[index...].joined(separator: "\n") : ""
        return Snippet(header: try parseHeader(headerLines.joined(separator: "\n")),
                       body: body, commentPrefix: prefix, shebang: shebang)
    }

    static func parseHeader(_ yaml: String) throws -> [String: Any] {
        do {
            guard let value = try Yams.load(yaml: yaml) else { return [:] }
            guard let dict = value as? [String: Any] else { throw ParseError.badHeader("not a dictionary") }
            return dict
        } catch let e as ParseError {
            throw e
        } catch {
            throw ParseError.badHeader(String(describing: error))
        }
    }

    static let modulePattern = try! NSRegularExpression(pattern: #"(^|\s)export\s|module\.exports|(^|\s)exports\.|defineExtension\s*\("#, options: [.anchorsMatchLines])

    public static func looksLikeModule(_ body: String) -> Bool {
        modulePattern.firstMatch(in: body, range: NSRange(location: 0, length: (body as NSString).length)) != nil
    }
}
