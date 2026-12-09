import Foundation

public struct Diagnostic: CustomStringConvertible, Sendable, Equatable {
    public enum Severity: String, Sendable { case error, warning, unsupported }
    public var severity: Severity
    public var message: String

    public init(_ severity: Severity, _ message: String) {
        self.severity = severity
        self.message = message
    }

    public var description: String { "\(severity.rawValue): \(message)" }
}

public struct OptionSpec: Sendable, Equatable {
    public enum Kind: String, Sendable { case string, boolean, multiple, secret, password, heading, unknown }
    public var identifier: String
    public var kind: Kind
    public var label: String
    public var description: String?
    public var defaultValue: String?
    public var values: [String]
    public var valueLabels: [String]
    public var hidden: Bool
}

public struct AppSpec: Sendable, Equatable {
    public var name: String?
    public var link: String?
    public var checkInstalled: Bool
    public var bundleIdentifiers: [String]
}

public enum ShellMode: String, Sendable { case login, nonlogin, none }
public enum KeyComboTarget: String, Sendable { case session, app, hid }

/// Where a script's source comes from.
public enum ScriptSource: Sendable, Equatable {
    case inline(String)
    case file(URL)

    public func read() throws -> String {
        switch self {
        case .inline(let s): return s
        case .file(let url): return try String(contentsOf: url, encoding: .utf8)
        }
    }
}

public enum ActionKind: Sendable, Equatable {
    case url(template: String, cleanQuery: Bool, spacesAsPlus: Bool)
    case keyPress(combos: [String], target: KeyComboTarget)
    case service(name: String)
    case shortcut(name: String)
    case appleScript(source: ScriptSource, handler: String?, parameters: [String])
    case shellScript(source: ScriptSource, interpreter: String?, stdinVariable: String?, mode: ShellMode)
    case javaScript(source: ScriptSource, isModule: Bool)
    /// One of Dropblip's own actions, such as `copy` or `open-path`.
    case builtin(String)
    /// A container whose only job is to show its submenu.
    case submenuOnly
    /// No action of its own; only before/after steps run (for example `after: copy`).
    case noop

    public var typeName: String {
        switch self {
        case .url: return "url"
        case .keyPress: return "key press"
        case .service: return "service"
        case .shortcut: return "shortcut"
        case .appleScript: return "applescript"
        case .shellScript: return "shell script"
        case .javaScript: return "javascript"
        case .builtin: return "builtin"
        case .submenuOnly: return "submenu"
        case .noop: return "noop"
        }
    }
}

public struct ActionSpec: Sendable, Equatable {
    public var title: String
    /// Icon specifier string; nil means draw the title as text.
    public var icon: String?
    public var identifier: String?
    public var requirements: [String]
    public var regex: String?
    public var requiredApps: [String]
    public var excludedApps: [String]
    public var app: AppSpec?
    public var before: String?
    public var after: String?
    public var stayVisible: Bool
    public var captureHtml: Bool
    public var captureRtf: Bool
    public var restorePasteboard: Bool
    public var wantsPrimaryDisplay: Bool
    public var submenu: [ActionSpec]
    public var kind: ActionKind
}

public struct ExtensionConfig: Sendable {
    public var identifier: String
    public var name: String
    public var description: String?
    public var icon: String?
    public var showAs: String?
    public var popclipVersion: Int?
    public var macosVersion: String?
    public var entitlements: [String]
    public var options: [OptionSpec]
    public var actions: [ActionSpec]
    /// The package folder, or nil for a snippet.
    public var packageURL: URL?
    public var diagnostics: [Diagnostic]

    /// True when the extension runs shell scripts or AppleScript, which Dropblip asks you to confirm.
    public var needsTrust: Bool {
        func check(_ a: ActionSpec) -> Bool {
            switch a.kind {
            case .shellScript, .appleScript: return true
            default: return a.submenu.contains(where: check)
            }
        }
        return actions.contains(where: check) || entitlements.contains("script")
    }

    public var hasErrors: Bool { diagnostics.contains { $0.severity == .error } }
}
