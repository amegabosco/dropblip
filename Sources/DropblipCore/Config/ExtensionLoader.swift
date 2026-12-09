import Foundation
import Yams

public enum ExtensionLoaderError: Error, CustomStringConvertible {
    case noConfigFile(URL)
    case unreadable(URL, String)
    case parse(String)
    case notADictionary

    public var description: String {
        switch self {
        case .noConfigFile(let url): return "No Config file found in \(url.lastPathComponent)"
        case .unreadable(let url, let why): return "Could not read \(url.lastPathComponent): \(why)"
        case .parse(let why): return "Could not parse config: \(why)"
        case .notADictionary: return "Config is not a dictionary"
        }
    }
}

/// Loads PopClip extensions (packages and snippets) into `ExtensionConfig`.
public enum ExtensionLoader {
    static let configNames = ["config.yaml", "config.yml", "config.json", "config.plist", "config.ts", "config.js"]

    /// Keys that describe the extension itself and are not inherited by actions.
    static let topLevelOnlyKeys: Set<String> = [
        "name", "identifier", "description", "keywords", "options", "actions", "action",
        "entitlements", "popclipversion", "macosversion", "module", "showas", "authservicelabel",
        "authkeychain", "offersmultipleinstances", "shellscriptrationale", "language", "note",
        "credits", "title", "submenu",
    ]

    // MARK: - Entry points

    /// Loads a `.popclipext` folder (or any folder holding a Config file).
    public static func loadPackage(at url: URL) throws -> ExtensionConfig {
        let fm = FileManager.default
        let contents = (try? fm.contentsOfDirectory(atPath: url.path)) ?? []
        var configFile: URL?
        for candidate in configNames {
            if let match = contents.first(where: { $0.lowercased() == candidate }) {
                configFile = url.appendingPathComponent(match)
                break
            }
        }
        guard let file = configFile else { throw ExtensionLoaderError.noConfigFile(url) }

        let raw: Any
        var injected: [String: Any] = [:]
        switch file.pathExtension.lowercased() {
        case "plist":
            guard let data = fm.contents(atPath: file.path) else { throw ExtensionLoaderError.unreadable(file, "no data") }
            do {
                raw = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            } catch { throw ExtensionLoaderError.parse(error.localizedDescription) }
        case "json":
            guard let data = fm.contents(atPath: file.path) else { throw ExtensionLoaderError.unreadable(file, "no data") }
            do {
                raw = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            } catch { throw ExtensionLoaderError.parse(error.localizedDescription) }
        case "js", "ts":
            let text = try readText(file)
            let snippet = try SnippetParser.parse(text)
            raw = snippet.header
            // The rest of the file is the extension's JavaScript; a JS config file is always a module.
            injected["module"] = file.lastPathComponent
        default:
            raw = try parseYAML(try readText(file))
        }
        guard var dict = KeyNormalizer.normalizeTree(raw) as? [String: Any] else {
            throw ExtensionLoaderError.notADictionary
        }
        for (k, v) in injected where dict[k] == nil { dict[k] = v }
        if dict["identifier"] == nil {
            dict["identifier"] = url.deletingPathExtension().lastPathComponent
        }
        return build(from: dict, packageURL: url)
    }

    /// Loads a snippet: plain YAML starting with `#popclip`, or a script with a commented YAML header.
    public static func loadSnippet(_ text: String) throws -> ExtensionConfig {
        let snippet = try SnippetParser.parse(text)
        guard var dict = KeyNormalizer.normalizeTree(snippet.header) as? [String: Any] else {
            throw ExtensionLoaderError.notADictionary
        }
        var diagnostics: [Diagnostic] = []
        if let body = snippet.body, !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            switch snippet.language(header: dict) {
            case .javaScript:
                dict["javascript"] = body
                if SnippetParser.looksLikeModule(body) { dict["module"] = true }
            case .typeScript:
                dict["javascript"] = body
                dict["typescript"] = true
                if SnippetParser.looksLikeModule(body) { dict["module"] = true }
            case .appleScript:
                dict["applescript"] = body
            case .shell(let interpreter):
                dict["shellscript"] = body
                if dict["interpreter"] == nil, let interpreter { dict["interpreter"] = interpreter }
            case .unknown:
                diagnostics.append(.init(.error, "Snippet has a script body but no language or interpreter"))
            }
        }
        var config = build(from: dict, packageURL: nil)
        config.diagnostics.insert(contentsOf: diagnostics, at: 0)
        return config
    }

    // MARK: - Building the model

    static func build(from dict: [String: Any], packageURL: URL?) -> ExtensionConfig {
        var diagnostics: [Diagnostic] = []
        let name = ConfigValues.string(dict["name"]) ?? {
            diagnostics.append(.init(.error, "Missing required key: name"))
            return "Untitled"
        }()
        let identifier = ConfigValues.string(dict["identifier"]) ?? name

        // Properties at top level apply to every action unless the action overrides them.
        var inherited = dict
        for key in topLevelOnlyKeys { inherited.removeValue(forKey: key) }

        var actionDicts: [[String: Any]]
        if let list = ConfigValues.dictList(dict["actions"]) {
            actionDicts = list
        } else if let single = ConfigValues.dict(dict["action"]) {
            actionDicts = [single]
        } else {
            // Single-action extension: the top level is the action.
            var single: [String: Any] = [:]
            if let submenu = dict["submenu"] { single["submenu"] = submenu }
            actionDicts = [single]
        }
        if dict["actions"] is String || dict["action"] is String {
            diagnostics.append(.init(.unsupported, "Actions defined by a JavaScript module are not supported yet"))
        }

        var context = BuildContext(extensionName: name, packageURL: packageURL, topLevel: inherited)
        context.isModule = dict["module"] != nil
        var actions: [ActionSpec] = []
        for (index, actionDict) in actionDicts.enumerated() {
            let (action, diags) = buildAction(actionDict, context: context, path: "action \(index + 1)")
            diagnostics.append(contentsOf: diags)
            if let action { actions.append(action) }
        }

        if ConfigValues.bool(dict["module"]) == true {
            actions = actions.map { action in
                var a = action
                if case .javaScript(let source, _) = a.kind { a.kind = .javaScript(source: source, isModule: true) }
                return a
            }
        }
        if dict["module"] != nil, actions.allSatisfy({ $0.kind == ActionKind.noop }) {
            // Module extensions define actions in code; we load them in a later milestone.
            if let moduleFile = ConfigValues.string(dict["module"]), let pkg = packageURL, moduleFile != "1", moduleFile != "true" {
                actions = [placeholderModuleAction(name: name, icon: ConfigValues.string(dict["icon"]), source: .file(pkg.appendingPathComponent(moduleFile)))]
            } else if let js = ConfigValues.string(dict["javascript"]) {
                actions = [placeholderModuleAction(name: name, icon: ConfigValues.string(dict["icon"]), source: .inline(js))]
            }
            diagnostics.append(.init(.unsupported, "JavaScript module extensions run in milestone 2"))
        }

        if actions.isEmpty {
            diagnostics.append(.init(.error, "Extension defines no actions"))
        }

        let options = (ConfigValues.dictList(dict["options"]) ?? []).enumerated().compactMap { index, raw -> OptionSpec? in
            buildOption(raw, index: index, diagnostics: &diagnostics)
        }

        return ExtensionConfig(
            identifier: identifier,
            name: name,
            description: ConfigValues.string(dict["description"]),
            icon: ConfigValues.isNull(dict["icon"]) ? nil : ConfigValues.string(dict["icon"]),
            showAs: ConfigValues.string(dict["showas"]),
            popclipVersion: ConfigValues.int(dict["popclipversion"]),
            macosVersion: ConfigValues.string(dict["macosversion"]),
            entitlements: ConfigValues.stringList(dict["entitlements"]) ?? [],
            options: options,
            actions: actions,
            packageURL: packageURL,
            diagnostics: diagnostics
        )
    }

    struct BuildContext {
        var extensionName: String
        var packageURL: URL?
        var topLevel: [String: Any]
        var isModule = false
    }

    static func placeholderModuleAction(name: String, icon: String?, source: ScriptSource) -> ActionSpec {
        ActionSpec(title: name, icon: icon, identifier: nil, requirements: ["text"], regex: nil,
                   requiredApps: [], excludedApps: [], app: nil, before: nil, after: nil,
                   stayVisible: false, captureHtml: false, captureRtf: false, restorePasteboard: false,
                   wantsPrimaryDisplay: false, submenu: [], kind: .javaScript(source: source, isModule: true))
    }

    static func buildAction(_ own: [String: Any], context: BuildContext, path: String) -> (ActionSpec?, [Diagnostic]) {
        var diagnostics: [Diagnostic] = []
        var fileDiagnostics: [Diagnostic] = []
        var merged = context.topLevel
        for (k, v) in own { merged[k] = v }
        let mergedSnapshot = merged

        func file(_ key: String) -> URL? {
            guard let name = ConfigValues.string(mergedSnapshot[key]) else { return nil }
            guard let pkg = context.packageURL else {
                fileDiagnostics.append(.init(.error, "\(path): \(key) needs a package folder"))
                return nil
            }
            let url = pkg.appendingPathComponent(name).standardizedFileURL
            if !url.path.hasPrefix(pkg.standardizedFileURL.path) {
                fileDiagnostics.append(.init(.error, "\(path): \(key) points outside the package"))
                return nil
            }
            if !FileManager.default.fileExists(atPath: url.path) {
                fileDiagnostics.append(.init(.error, "\(path): file not found: \(name)"))
            }
            return url
        }

        // Pick the action type from the action's own keys first, then from inherited ones.
        var kind = determineKind(own, merged: merged, file: file, path: path, diagnostics: &diagnostics)
        if kind == nil {
            kind = determineKind(merged, merged: merged, file: file, path: path, diagnostics: &diagnostics)
        }
        diagnostics.append(contentsOf: fileDiagnostics)

        var submenu: [ActionSpec] = []
        if let subs = ConfigValues.dictList(own["submenu"]) {
            let child = BuildContext(extensionName: context.extensionName, packageURL: context.packageURL, topLevel: inheritable(merged))
            for (i, s) in subs.enumerated() {
                let (a, d) = buildAction(s, context: child, path: "\(path).\(i + 1)")
                diagnostics.append(contentsOf: d)
                if let a { submenu.append(a) }
            }
        } else if own["submenu"] != nil {
            diagnostics.append(.init(.unsupported, "\(path): dynamic submenus run in milestone 3"))
        }

        var finalKind: ActionKind = kind ?? ActionKind.noop
        if finalKind == .noop, !submenu.isEmpty { finalKind = .submenuOnly }
        if finalKind == .noop {
            // An action with no type still works with before/after steps (for example `after: copy`).
            if merged["before"] == nil && merged["after"] == nil && !context.isModule {
                diagnostics.append(.init(.warning, "\(path): action has no type and no before/after step"))
            }
        }

        let regex = ConfigValues.string(merged["regex"])
        if let regex, (try? NSRegularExpression(pattern: regex)) == nil {
            diagnostics.append(.init(.error, "\(path): invalid regex \(regex)"))
        }

        let rawRequirements = ConfigValues.stringList(merged["requirements"]) ?? ["text"]
        let requirements = rawRequirements.map(Requirement.normalize)
        for r in requirements where !Requirement.isKnown(r) {
            diagnostics.append(.init(.unsupported, "\(path): unknown requirement \(r)"))
        }

        let icon: String?
        if own.keys.contains("icon") {
            icon = ConfigValues.isNull(own["icon"]) ? nil : ConfigValues.string(own["icon"])
        } else {
            icon = ConfigValues.isNull(merged["icon"]) ? nil : ConfigValues.string(merged["icon"])
        }

        var app: AppSpec?
        if let a = ConfigValues.dictList(merged["app"])?.first {
            app = AppSpec(name: ConfigValues.string(a["name"]), link: ConfigValues.string(a["link"]),
                          checkInstalled: ConfigValues.bool(a["checkinstalled"]) ?? false,
                          bundleIdentifiers: ConfigValues.stringList(a["bundleidentifiers"]) ?? [])
        }

        for step in [merged["before"], merged["after"]].compactMap({ ConfigValues.string($0) }) {
            let s = ConfigValues.normalizeToken(step)
            if !Steps.known.contains(s) {
                diagnostics.append(.init(.unsupported, "\(path): unknown step \(step)"))
            }
        }

        let action = ActionSpec(
            title: ConfigValues.string(own["title"]) ?? ConfigValues.string(merged["title"]) ?? context.extensionName,
            icon: icon,
            identifier: ConfigValues.string(merged["identifier"]),
            requirements: requirements,
            regex: regex,
            requiredApps: ConfigValues.stringList(merged["requiredapps"]) ?? [],
            excludedApps: ConfigValues.stringList(merged["excludedapps"]) ?? [],
            app: app,
            before: ConfigValues.string(merged["before"]).map(ConfigValues.normalizeToken),
            after: ConfigValues.string(merged["after"]).map(ConfigValues.normalizeToken),
            stayVisible: ConfigValues.bool(merged["stayvisible"]) ?? false,
            captureHtml: ConfigValues.bool(merged["capturehtml"]) ?? false,
            captureRtf: ConfigValues.bool(merged["capturertf"]) ?? false,
            restorePasteboard: ConfigValues.bool(merged["restorepasteboard"]) ?? false,
            wantsPrimaryDisplay: ConfigValues.bool(merged["wantsprimarydisplay"]) ?? false,
            submenu: submenu,
            kind: finalKind
        )
        return (action, diagnostics)
    }

    static func inheritable(_ dict: [String: Any]) -> [String: Any] {
        var d = dict
        for key in ["title", "submenu", "identifier"] { d.removeValue(forKey: key) }
        return d
    }

    static func determineKind(_ dict: [String: Any], merged: [String: Any], file: (String) -> URL?,
                              path: String, diagnostics: inout [Diagnostic]) -> ActionKind? {
        if let b = ConfigValues.string(dict["builtin"]) {
            return .builtin(b)
        }
        if let url = ConfigValues.string(dict["url"]) {
            return .url(template: url,
                        cleanQuery: ConfigValues.bool(merged["cleanquery"]) ?? false,
                        spacesAsPlus: ConfigValues.bool(merged["spacesasplus"]) ?? false)
        }
        if dict["keycombo"] != nil || dict["keycombos"] != nil {
            var combos: [String] = []
            for raw in [dict["keycombo"], dict["keycombos"]] {
                if let list = raw as? [Any] {
                    combos += list.compactMap(KeyComboText.fromConfig)
                } else if let raw, let c = KeyComboText.fromConfig(raw) {
                    combos.append(c)
                }
            }
            let target = KeyComboTarget(rawValue: ConfigValues.string(merged["keycombotarget"])?.lowercased() ?? "session") ?? .session
            return .keyPress(combos: combos, target: target)
        }
        if let name = ConfigValues.string(dict["servicename"]) {
            return .service(name: name)
        }
        if let name = ConfigValues.string(dict["shortcutname"]) {
            return .shortcut(name: name)
        }
        if dict["applescript"] != nil || dict["applescriptfile"] != nil || dict["applescriptcall"] != nil {
            var source: ScriptSource?
            if let s = ConfigValues.string(dict["applescript"]) { source = .inline(s) }
            else if let url = file("applescriptfile") { source = .file(url) }
            var handler: String?
            var params: [String] = []
            if let call = ConfigValues.dict(merged["applescriptcall"]) {
                handler = ConfigValues.string(call["handler"])
                params = ConfigValues.stringList(call["parameters"]) ?? []
            }
            guard let source else {
                diagnostics.append(.init(.error, "\(path): AppleScript action has no script"))
                return ActionKind.noop
            }
            return .appleScript(source: source, handler: handler, parameters: params)
        }
        if dict["shellscript"] != nil || dict["shellscriptfile"] != nil {
            var source: ScriptSource?
            if let s = ConfigValues.string(dict["shellscript"]) { source = .inline(s) }
            else if let url = file("shellscriptfile") { source = .file(url) }
            guard let source else {
                diagnostics.append(.init(.error, "\(path): shell script action has no script"))
                return ActionKind.noop
            }
            let mode = ShellMode(rawValue: ConfigValues.string(merged["shellmode"])?.lowercased() ?? "login") ?? .login
            return .shellScript(source: source,
                                interpreter: ConfigValues.string(merged["interpreter"]),
                                stdinVariable: ConfigValues.string(merged["stdin"]),
                                mode: mode)
        }
        if dict["javascript"] != nil || dict["javascriptfile"] != nil {
            var source: ScriptSource?
            if let s = ConfigValues.string(dict["javascript"]) { source = .inline(s) }
            else if let url = file("javascriptfile") { source = .file(url) }
            guard let source else { return ActionKind.noop }
            diagnostics.append(.init(.unsupported, "\(path): JavaScript actions run in milestone 2"))
            return .javaScript(source: source, isModule: ConfigValues.bool(merged["module"]) ?? false)
        }
        return nil
    }

    static func buildOption(_ raw: [String: Any], index: Int, diagnostics: inout [Diagnostic]) -> OptionSpec? {
        guard let id = ConfigValues.string(raw["identifier"]) else {
            diagnostics.append(.init(.error, "option \(index + 1): missing identifier"))
            return nil
        }
        let kindName = ConfigValues.string(raw["type"])?.lowercased() ?? "string"
        let kind = OptionSpec.Kind(rawValue: kindName) ?? .unknown
        if kind == .unknown {
            diagnostics.append(.init(.unsupported, "option \(id): type \(kindName)"))
        }
        var defaultValue: String?
        if let b = raw["defaultvalue"] as? Bool { defaultValue = b ? "1" : "0" }
        else { defaultValue = ConfigValues.string(raw["defaultvalue"]) }
        if kind == .boolean, let d = defaultValue, let b = ConfigValues.bool(d) { defaultValue = b ? "1" : "0" }
        let values = ConfigValues.stringList(raw["values"]) ?? []
        if kind == .multiple, defaultValue == nil { defaultValue = values.first }
        if kind == .boolean, defaultValue == nil { defaultValue = "1" }
        return OptionSpec(
            identifier: id,
            kind: kind,
            label: ConfigValues.string(raw["label"]) ?? id,
            description: ConfigValues.string(raw["description"]),
            defaultValue: defaultValue,
            values: values,
            valueLabels: ConfigValues.stringList(raw["valuelabels"]) ?? values,
            hidden: ConfigValues.bool(raw["hidden"]) ?? false
        )
    }

    // MARK: - Helpers

    static func readText(_ url: URL) throws -> String {
        do { return try String(contentsOf: url, encoding: .utf8) }
        catch { throw ExtensionLoaderError.unreadable(url, error.localizedDescription) }
    }

    static func parseYAML(_ text: String) throws -> Any {
        do {
            guard let value = try Yams.load(yaml: text) else { throw ExtensionLoaderError.notADictionary }
            return value
        } catch let e as ExtensionLoaderError {
            throw e
        } catch {
            throw ExtensionLoaderError.parse(String(describing: error))
        }
    }
}

public enum Steps {
    public static let known: Set<String> = [
        "cut", "copy", "paste", "paste-plain", "copy-result", "paste-result", "preview-result",
        "show-result", "show-status", "popclip-appear", "copy-selection",
    ]
}

/// Converts the forms a key combo can take in a config into Dropblip's text form.
enum KeyComboText {
    static func fromConfig(_ raw: Any) -> String? {
        if let s = raw as? String { return s }
        if let n = ConfigValues.int(raw) { return String(format: "0x%02lx", n) }
        if let d = raw as? [String: Any] {
            // Legacy dictionary form: keyChar or keyCode plus numeric modifier flags.
            let flags = ConfigValues.int(d["modifiers"]) ?? 0
            if let ch = ConfigValues.string(d["keychar"]) { return "flags:\(flags) \(ch)" }
            if let code = ConfigValues.int(d["keycode"]) { return "flags:\(flags) " + String(format: "0x%02lx", code) }
        }
        return nil
    }
}
