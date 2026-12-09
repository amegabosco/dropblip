import AppKit
import DropblipCore

/// Dropblip's own actions. They are written as snippets so they go through the same loader
/// and matcher as PopClip extensions, using a `builtin` key that PopClip doesn't have.
enum BuiltIns {
    static let installSnippetIdentifier = "dropblip.builtin.install"

    static let snippets: [String] = [
        """
        #popclip
        name: Install Extension
        identifier: dropblip.builtin.install
        builtin: install-snippet
        icon: symbol:puzzlepiece.extension
        """,
        """
        #popclip
        name: Open Path
        identifier: dropblip.builtin.open-path
        builtin: open-path
        requirements: [path]
        icon: symbol:arrow.up.forward.square
        """,
        """
        #popclip
        name: Open Link
        identifier: dropblip.builtin.open-link
        builtin: open-link
        requirements: [url]
        icon: symbol:safari
        """,
        """
        #popclip
        name: Cut
        identifier: dropblip.builtin.cut
        builtin: cut
        requirements: [cut]
        icon: null
        """,
        """
        #popclip
        name: Copy
        identifier: dropblip.builtin.copy
        builtin: copy
        requirements: [copy]
        icon: null
        """,
        """
        #popclip
        name: Paste
        identifier: dropblip.builtin.paste
        builtin: paste
        requirements: [paste]
        icon: null
        """,
    ]

    static let extensions: [ExtensionConfig] = snippets.compactMap { try? ExtensionLoader.loadSnippet($0) }

    static func run(_ name: String, inv: ActionInvocation, completion: @escaping (ActionOutcome) -> Void) {
        let pid = inv.selection.app.processIdentifier
        func keys(_ combo: String) {
            KeyPresser.press(try! KeyCombo.parse(combo), target: .session, pid: pid)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { completion(.success(nil)) }
        }
        switch name {
        case "copy":
            if !inv.selection.readByCopying {
                keys("command c")
            } else {
                // Selection came from our own ⌘C fallback; copy the text directly.
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(inv.input.fullText, forType: .string)
                completion(.success(nil))
            }
        case "cut":
            keys("command x")
        case "paste":
            keys("command v")
        case "open-path":
            let url = URL(fileURLWithPath: inv.input.text)
            if inv.modifiers.contains(.option) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } else {
                NSWorkspace.shared.open(url)
            }
            completion(.success(nil))
        case "open-link":
            if let url = URL(string: inv.input.text) {
                NSWorkspace.shared.open(url)
                completion(.success(nil))
            } else {
                completion(.failure("Not a valid link"))
            }
        case "install-snippet":
            let delegate = NSApp.delegate as? AppDelegate
            delegate?.store.installSnippetInteractively(inv.input.fullText)
            completion(.success(nil))
        default:
            completion(.failure("Unknown built-in action \(name)"))
        }
    }
}
