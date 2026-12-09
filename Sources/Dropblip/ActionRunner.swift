import AppKit
import DropblipCore

enum ActionOutcome {
    /// Success, with optional text output for the `after` step.
    case success(String?)
    case failure(String)
    /// The extension asked for its settings to be opened (shell exit code 2, AppleScript error 502).
    case settingsRequired(String?)
}

struct ActionInvocation {
    let ext: ExtensionConfig
    let action: ActionSpec
    let input: MatchedInput
    let selection: Selection
    let options: [String: String]
    let modifiers: NSEvent.ModifierFlags

    var variables: ScriptVariables {
        ScriptVariables(input: input, context: selection.context, extensionIdentifier: ext.identifier,
                        actionIdentifier: action.identifier, options: options,
                        modifierFlags: modifiers.intersection(.deviceIndependentFlagsMask).rawValue,
                        html: selection.html)
    }
}

/// Runs an action: before step, the action itself, then the after step.
final class ActionRunner {
    weak var popup: PopupController?

    func run(_ inv: ActionInvocation, completion: @escaping (ActionOutcome) -> Void) {
        performStep(inv.action.before, inv: inv, result: nil) { [weak self] in
            guard let self else { return }
            self.execute(inv) { outcome in
                switch outcome {
                case .success(let output):
                    self.performStep(inv.action.after, inv: inv, result: output) { completion(outcome) }
                case .failure, .settingsRequired:
                    completion(outcome)
                }
            }
        }
    }

    // MARK: - Executing each action type

    private func execute(_ inv: ActionInvocation, completion: @escaping (ActionOutcome) -> Void) {
        let vars = inv.variables
        switch inv.action.kind {
        case .noop, .submenuOnly:
            completion(.success(nil))

        case .builtin(let name):
            BuiltIns.run(name, inv: inv, completion: completion)

        case .url(let template, let cleanQuery, let spacesAsPlus):
            let s = vars.urlString(template: template, cleanQuery: cleanQuery, spacesAsPlus: spacesAsPlus,
                                   quoteText: inv.modifiers.contains(.option))
            guard let url = URL(string: s) else { completion(.failure("Invalid URL: \(s)")); return }
            // Holding ⌘ opens in the background, like PopClip.
            let config = NSWorkspace.OpenConfiguration()
            config.activates = !inv.modifiers.contains(.command)
            NSWorkspace.shared.open(url, configuration: config) { _, error in
                let outcome: ActionOutcome = error.map { ActionOutcome.failure($0.localizedDescription) } ?? .success(nil)
                DispatchQueue.main.async { completion(outcome) }
            }

        case .keyPress(let combos, let target):
            do {
                let steps = try combos.map(KeyCombo.parseStep)
                KeyPresser.run(steps, target: target, pid: inv.selection.app.processIdentifier) { completion(.success(nil)) }
            } catch {
                completion(.failure(String(describing: error)))
            }

        case .service(let name):
            let pb = NSPasteboard(name: NSPasteboard.Name("Dropblip.service.\(UUID().uuidString)"))
            pb.clearContents()
            pb.setString(inv.input.text, forType: .string)
            if NSPerformService(name, pb) {
                completion(.success(pb.string(forType: .string)))
            } else {
                completion(.failure("Service \(name) failed"))
            }
            pb.releaseGlobally()

        case .shortcut(let name):
            ShellRunner.runShortcut(name: name, input: inv.input.text, completion: completion)

        case .appleScript(let source, let handler, let parameters):
            guard ensureTrusted(inv.ext) else { completion(.failure("Not allowed")); return }
            AppleScriptRunner.run(source: source, handler: handler, parameters: parameters, variables: vars, completion: completion)

        case .shellScript(let source, let interpreter, let stdinVariable, let mode):
            guard ensureTrusted(inv.ext) else { completion(.failure("Not allowed")); return }
            ShellRunner.run(source: source, interpreter: interpreter, stdinVariable: stdinVariable, mode: mode,
                            variables: vars, workingDirectory: inv.ext.packageURL,
                            popclipVersion: inv.ext.popclipVersion, completion: completion)

        case .javaScript:
            completion(.failure("JavaScript extensions aren't supported yet (milestone 2)"))
        }
    }

    // MARK: - Before and after steps

    private func performStep(_ step: String?, inv: ActionInvocation, result: String?, completion: @escaping () -> Void) {
        guard let step else { completion(); return }
        let pid = inv.selection.app.processIdentifier
        let pasteboard = NSPasteboard.general

        func keys(_ combo: String, then: @escaping () -> Void) {
            KeyPresser.press(try! KeyCombo.parse(combo), target: .session, pid: pid)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: then)
        }
        func copyResult() -> Bool {
            guard let result, !result.isEmpty else { return false }
            pasteboard.clearContents()
            pasteboard.setString(result, forType: .string)
            return true
        }

        switch step {
        case "cut": keys("command x", then: completion)
        case "copy": keys("command c", then: completion)
        case "paste": keys("command v", then: completion)
        case "paste-plain": keys("command option shift v", then: completion)
        case "copy-selection":
            pasteboard.clearContents()
            pasteboard.setString(inv.input.fullText, forType: .string)
            popup?.flashStatus(success: true)
            completion()
        case "copy-result":
            if copyResult() { popup?.flashStatus(success: true) }
            completion()
        case "paste-result":
            let snapshot = inv.action.restorePasteboard ? PasteboardSnapshot(pasteboard) : nil
            guard copyResult() else { completion(); return }
            if inv.selection.isEditable {
                keys("command v") {
                    if let snapshot {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { snapshot.restore(to: pasteboard) }
                    }
                    completion()
                }
            } else {
                popup?.flashStatus(success: true)
                completion()
            }
        case "show-result", "preview-result":
            // preview-result (click to paste) comes in milestone 3; for now it shows the result too.
            _ = copyResult()
            if let result { popup?.showText(String(result.prefix(160))) }
            completion()
        case "show-status":
            popup?.flashStatus(success: true)
            completion()
        case "popclip-appear":
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                self?.popup?.reshowForCurrentSelection()
                completion()
            }
        default:
            completion()
        }
    }

    // MARK: - Trust

    /// Shell and AppleScript actions run code on your Mac; Dropblip asks once per extension.
    private func ensureTrusted(_ ext: ExtensionConfig) -> Bool {
        if ext.identifier.hasPrefix("dropblip.builtin") || Preferences.trustedExtensions.contains(ext.identifier) { return true }
        let ok = TrustPrompt.confirm(ext)
        if ok { Preferences.trustedExtensions.insert(ext.identifier) }
        return ok
    }
}

enum TrustPrompt {
    static func confirm(_ ext: ExtensionConfig) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Allow “\(ext.name)” to run scripts?"
        var lines: [String] = []
        func describe(_ a: ActionSpec) {
            switch a.kind {
            case .shellScript: lines.append("• \(a.title): shell script")
            case .appleScript: lines.append("• \(a.title): AppleScript")
            default: break
            }
            a.submenu.forEach(describe)
        }
        ext.actions.forEach(describe)
        alert.informativeText = "This extension runs code on your Mac with your permissions:\n" + lines.joined(separator: "\n")
            + "\n\nOnly allow extensions you trust."
        alert.addButton(withTitle: "Allow")
        alert.addButton(withTitle: "Don’t Allow")
        return alert.runModal() == .alertFirstButtonReturn
    }
}
