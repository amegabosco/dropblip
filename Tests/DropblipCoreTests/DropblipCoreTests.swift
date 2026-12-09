import XCTest
@testable import DropblipCore

final class KeyNormalizerTests: XCTestCase {
    func testSpellingsCollapse() {
        for k in ["Shell Script File", "shellScriptFile", "shell_script_file", "shell-script-file"] {
            XCTAssertEqual(KeyNormalizer.normalize(k), "shellscriptfile", k)
        }
        XCTAssertEqual(KeyNormalizer.normalize("captureHTML"), "capturehtml")
        XCTAssertEqual(KeyNormalizer.normalize("URL"), "url")
        XCTAssertEqual(KeyNormalizer.normalize("keyComboTarget"), "keycombotarget")
    }

    func testLegacyNames() {
        XCTAssertEqual(KeyNormalizer.normalize("Extension Name"), "name")
        XCTAssertEqual(KeyNormalizer.normalize("Option Default Value"), "defaultvalue")
        XCTAssertEqual(KeyNormalizer.normalize("Required Software Version"), "popclipversion")
        XCTAssertEqual(KeyNormalizer.normalize("Pass HTML"), "capturehtml")
        XCTAssertEqual(KeyNormalizer.normalize("Blocked Apps"), "excludedapps")
        XCTAssertEqual(KeyNormalizer.normalize("options"), "options")
    }

    func testLocalizedDictionaryKeptIntact() {
        let tree = KeyNormalizer.normalizeTree(["Title": ["en": "Hello", "zh-Hans": "你好"]]) as! [String: Any]
        let title = tree["title"] as! [String: Any]
        XCTAssertNotNil(title["zh-Hans"])
        XCTAssertEqual(Localized.string(title, preferred: ["zh-Hans"]), "你好")
        XCTAssertEqual(Localized.string(title, preferred: ["de"]), "Hello")
    }
}

final class SnippetTests: XCTestCase {
    func testConfigSnippet() throws {
        let config = try ExtensionLoader.loadSnippet("""
        #popclip
        name: Wikipedia
        url: https://en.wikipedia.org/w/index.php?search=***
        """)
        XCTAssertEqual(config.name, "Wikipedia")
        XCTAssertEqual(config.actions.count, 1)
        XCTAssertEqual(config.actions[0].kind, .url(template: "https://en.wikipedia.org/w/index.php?search=***", cleanQuery: false, spacesAsPlus: false))
    }

    func testShellSnippetWithShebang() throws {
        let config = try ExtensionLoader.loadSnippet("""
        #!/usr/bin/env python3
        # #popclip
        # name: Upper
        # after: paste-result
        import os
        print(os.environ['POPCLIP_TEXT'].upper(), end='')
        """)
        XCTAssertEqual(config.name, "Upper")
        guard case .shellScript(let source, let interpreter, _, let mode) = config.actions[0].kind else {
            return XCTFail("expected shell script, got \(config.actions[0].kind)")
        }
        XCTAssertEqual(interpreter, "/usr/bin/env python3")
        XCTAssertEqual(mode, .login)
        XCTAssertTrue(try source.read().hasPrefix("import os"))
        XCTAssertEqual(config.actions[0].after, "paste-result")
    }

    func testShellSnippetWithInterpreter() throws {
        let config = try ExtensionLoader.loadSnippet("""
        # #popclip
        # name: Say
        # interpreter: zsh
        say $POPCLIP_TEXT
        """)
        guard case .shellScript(let source, let interpreter, _, _) = config.actions[0].kind else { return XCTFail() }
        XCTAssertEqual(interpreter, "zsh")
        XCTAssertEqual(try source.read(), "say $POPCLIP_TEXT")
    }

    func testAppleScriptSnippet() throws {
        let config = try ExtensionLoader.loadSnippet("""
        -- #popclip
        -- name: Notify
        display notification "{popclip text}"
        """)
        guard case .appleScript(let source, nil, []) = config.actions[0].kind else { return XCTFail("\(config.actions[0].kind)") }
        XCTAssertEqual(try source.read(), "display notification \"{popclip text}\"")
        XCTAssertTrue(config.needsTrust)
    }

    func testJavaScriptSnippetIsMarkedUnsupported() throws {
        let config = try ExtensionLoader.loadSnippet("""
        // #popclip
        // name: Reverse
        // language: javascript
        // after: paste-result
        return popclip.input.text.split('').reverse().join('');
        """)
        guard case .javaScript(_, let isModule) = config.actions[0].kind else { return XCTFail() }
        XCTAssertFalse(isModule)
        XCTAssertTrue(config.diagnostics.contains { $0.severity == .unsupported })
    }

    func testNotASnippet() {
        XCTAssertFalse(SnippetParser.isSnippet("hello world"))
        XCTAssertTrue(SnippetParser.isSnippet("# popclip\nname: X\nurl: https://x/?q=***"))
    }
}

final class PackageTests: XCTestCase {
    func fixture(_ name: String) -> URL {
        Bundle.module.resourceURL!.appendingPathComponent("Fixtures").appendingPathComponent(name)
    }

    func testLegacyPlistPackage() throws {
        let config = try ExtensionLoader.loadPackage(at: fixture("Legacy.popclipext"))
        XCTAssertFalse(config.hasErrors, "\(config.diagnostics)")
        XCTAssertEqual(config.name, "Legacy Shout")
        XCTAssertEqual(config.identifier, "com.example.legacy-shout")
        XCTAssertEqual(config.popclipVersion, 701)
        let action = config.actions[0]
        XCTAssertEqual(action.title, "Shout")
        XCTAssertEqual(action.icon, "icon.png")
        XCTAssertEqual(action.requirements, ["copy", "paste"])
        XCTAssertEqual(action.after, "paste-result")
        XCTAssertEqual(action.excludedApps, ["com.apple.Terminal"])
        guard case .shellScript(.file(let url), nil, nil, .login) = action.kind else { return XCTFail("\(action.kind)") }
        XCTAssertEqual(url.lastPathComponent, "shout.sh")
        XCTAssertEqual(config.options.first?.identifier, "suffix")
        XCTAssertEqual(config.options.first?.defaultValue, "!")
    }

    func testYamlPackageInheritanceAndTypes() throws {
        let config = try ExtensionLoader.loadPackage(at: fixture("Modern.popclipext"))
        XCTAssertFalse(config.hasErrors, "\(config.diagnostics)")
        let byTitle = Dictionary(uniqueKeysWithValues: config.actions.map { ($0.title, $0) })
        XCTAssertEqual(byTitle["Search"]?.icon, "circle filled M")
        XCTAssertNil(byTitle["Search"]?.after, "after: null overrides the inherited step")
        XCTAssertEqual(byTitle["Count"]?.after, "show-result")
        XCTAssertNil(byTitle["Only digits"]?.icon)
        XCTAssertEqual(byTitle["Only digits"]?.regex, #"\d+"#)
        XCTAssertEqual(byTitle["Loud only"]?.kind, .keyPress(combos: ["command b"], target: .session))
        XCTAssertEqual(byTitle["More"]?.kind, .submenuOnly)
        XCTAssertEqual(byTitle["More"]?.submenu.first?.title, "Child")
        XCTAssertEqual(config.options.map(\.defaultValue), ["google", "0"])
    }
}

final class MatcherTests: XCTestCase {
    func action(_ requirements: [String], regex: String? = nil, required: [String] = [], excluded: [String] = []) -> ActionSpec {
        ActionSpec(title: "T", icon: nil, identifier: nil, requirements: requirements.map(Requirement.normalize), regex: regex,
                   requiredApps: required, excludedApps: excluded, app: nil, before: nil, after: nil, stayVisible: false,
                   captureHtml: false, captureRtf: false, restorePasteboard: false, wantsPrimaryDisplay: false,
                   submenu: [], kind: .noop)
    }

    func testTextAndPaste() {
        let ctx = SelectionContext(text: "hi", canPaste: false)
        XCTAssertNotNil(ActionMatcher.match(action(["text"]), context: ctx))
        XCTAssertNil(ActionMatcher.match(action(["paste"]), context: ctx))
        XCTAssertNotNil(ActionMatcher.match(action(["!paste"]), context: ctx))
    }

    func testURLNarrowing() {
        let ctx = SelectionContext(text: "see https://example.com/a(b). ok")
        XCTAssertEqual(ActionMatcher.match(action(["url"]), context: ctx)?.text, "https://example.com/a(b)")
        XCTAssertNil(ActionMatcher.match(action(["isurl"]), context: ctx))
        XCTAssertNotNil(ActionMatcher.match(action(["isurl"]), context: SelectionContext(text: " https://x.org ")))
    }

    func testPathNarrowing() {
        let exists: (String) -> Bool = { $0 == "/Users/yao/Documents/My File.txt" || $0 == "/tmp" }
        let a = action(["path"])
        XCTAssertEqual(ActionMatcher.match(a, context: SelectionContext(text: " \"/Users/yao/Documents/My File.txt\" "), fileExists: exists)?.text,
                       "/Users/yao/Documents/My File.txt")
        XCTAssertEqual(TextDetectors.path(from: "~/Documents/My\\ File.txt", home: "/Users/yao"), "/Users/yao/Documents/My File.txt")
        XCTAssertEqual(TextDetectors.path(from: "file:///tmp"), "/tmp")
        XCTAssertNil(ActionMatcher.match(a, context: SelectionContext(text: "/nope"), fileExists: exists))
        XCTAssertNil(TextDetectors.path(from: "relative/path"))
    }

    func testRegexAndApps() {
        let ctx = SelectionContext(text: "order 12345 shipped", appBundleIdentifier: "com.apple.Safari")
        XCTAssertEqual(ActionMatcher.match(action(["text"], regex: #"\d+"#), context: ctx)?.text, "12345")
        XCTAssertNil(ActionMatcher.match(action(["text"], regex: "^x"), context: ctx))
        XCTAssertNil(ActionMatcher.match(action(["text"], excluded: ["com.apple.Safari"]), context: ctx))
        XCTAssertNil(ActionMatcher.match(action(["text"], required: ["com.apple.Notes"]), context: ctx))
    }

    func testOptionRequirement() {
        let ctx = SelectionContext(text: "x")
        XCTAssertNotNil(ActionMatcher.match(action(["option-loud=1"]), context: ctx, options: ["loud": "1"]))
        XCTAssertNil(ActionMatcher.match(action(["option-loud=1"]), context: ctx, options: ["loud": "0"]))
        XCTAssertNotNil(ActionMatcher.match(action(["option-engine=ddg"]), context: ctx, options: ["engine": "ddg"]))
    }
}

final class RunningTests: XCTestCase {
    func vars(_ text: String, options: [String: String] = [:]) -> ScriptVariables {
        ScriptVariables(input: MatchedInput(text: text, fullText: text, urls: [], regexGroups: []),
                        context: SelectionContext(text: text, appBundleIdentifier: "com.apple.Notes"),
                        extensionIdentifier: "x", actionIdentifier: nil, options: options)
    }

    func testURLTemplate() {
        let v = vars("a b&c", options: ["engine": "ddg"])
        XCTAssertEqual(v.urlString(template: "https://s/?q=***", cleanQuery: false, spacesAsPlus: false), "https://s/?q=a%20b%26c")
        XCTAssertEqual(v.urlString(template: "https://s/?q={popclip text}", cleanQuery: false, spacesAsPlus: true), "https://s/?q=a+b%26c")
        XCTAssertEqual(v.urlString(template: "https://{popclip option engine}.com/?q=***", cleanQuery: false, spacesAsPlus: false),
                       "https://ddg.com/?q=a%20b%26c")
    }

    func testEnvironment() {
        let v = vars("hi", options: ["apiKey": "k"])
        XCTAssertEqual(v.values["POPCLIP_TEXT"], "hi")
        XCTAssertEqual(v.values["POPCLIP_OPTION_APIKEY"], "k")
        XCTAssertEqual(v.values["POPCLIP_BUNDLE_IDENTIFIER"], "com.apple.Notes")
    }

    func testAppleScriptFill() {
        let v = vars(#"say "hi" \ bye"#)
        XCTAssertEqual(v.fill(#"return "{popclip text}""#, transform: ScriptVariables.appleScriptEscape), #"return "say \"hi\" \\ bye""#)
        XCTAssertEqual(v.value(forParameter: "popclip text"), #"say "hi" \ bye"#)
    }

    func testKeyCombos() throws {
        XCTAssertEqual(try KeyCombo.parse("command b"), KeyCombo(keyCode: 0x0B, modifiers: [.command]))
        XCTAssertEqual(try KeyCombo.parse("cmd shift ;"), KeyCombo(keyCode: 0x29, modifiers: [.command, .shift]))
        XCTAssertEqual(try KeyCombo.parse("option 0x74"), KeyCombo(keyCode: 0x74, modifiers: [.option]))
        XCTAssertEqual(try KeyCombo.parse("return"), KeyCombo(keyCode: 0x24, modifiers: []))
        XCTAssertEqual(try KeyCombo.parse("numpad 5"), KeyCombo(keyCode: 0x57, modifiers: []))
        XCTAssertEqual(try KeyCombo.parse("⌘⇧B"), KeyCombo(keyCode: 0x0B, modifiers: [.command, .shift]))
        XCTAssertEqual(try KeyCombo.parseStep("wait 50"), .wait(milliseconds: 50))
        XCTAssertThrowsError(try KeyCombo.parse("hyper q"))
    }
}
