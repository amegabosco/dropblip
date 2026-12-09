import AppKit
import ApplicationServices
import DropblipCore

/// A selection read from another app, plus what we know about where it is.
struct Selection {
    var text: String
    var app: NSRunningApplication
    /// Selection bounds in Cocoa screen coordinates (origin bottom-left), if the app reports them.
    var bounds: NSRect?
    var isEditable: Bool
    var html: String?
    /// True when we read the text with a simulated ⌘C because Accessibility couldn't.
    var readByCopying = false

    var context: SelectionContext {
        SelectionContext(
            text: text,
            appBundleIdentifier: app.bundleIdentifier,
            appName: app.localizedName,
            canCut: isEditable,
            canPaste: isEditable && NSPasteboard.general.string(forType: .string) != nil,
            hasFormatting: false,
            browserURL: nil,
            browserTitle: nil
        )
    }
}

enum SelectionReader {
    /// Reads the selected text of `app`, through Accessibility first and simulated ⌘C as a fallback.
    static func read(from app: NSRunningApplication, completion: @escaping (Selection?) -> Void) {
        if let selection = readWithAccessibility(app: app) {
            completion(selection)
            return
        }
        guard let id = app.bundleIdentifier, Preferences.copyFallbackApps.contains(id) else {
            completion(nil)
            return
        }
        readWithCopy(app: app, completion: completion)
    }

    static func readWithAccessibility(app: NSRunningApplication) -> Selection? {
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        guard let focused: AXUIElement = attribute(appElement, kAXFocusedUIElementAttribute) else { return nil }
        guard let text: String = attribute(focused, kAXSelectedTextAttribute), !text.isEmpty else { return nil }

        var bounds: NSRect?
        if let rangeValue: AXValue = attribute(focused, kAXSelectedTextRangeAttribute) {
            var result: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(focused, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                          rangeValue, &result) == .success,
               let value = result, CFGetTypeID(value) == AXValueGetTypeID() {
                var rect = CGRect.zero
                if AXValueGetValue(value as! AXValue, .cgRect, &rect), rect.width > 0 || rect.height > 0 {
                    bounds = cocoaRect(fromAX: rect)
                }
            }
        }

        var settable: DarwinBoolean = false
        AXUIElementIsAttributeSettable(focused, kAXValueAttribute as CFString, &settable)
        let role: String? = attribute(focused, kAXRoleAttribute)
        let editable = settable.boolValue || role == (kAXTextAreaRole as String) || role == (kAXTextFieldRole as String)

        return Selection(text: text, app: app, bounds: bounds, isEditable: editable, html: nil)
    }

    /// Simulates ⌘C, reads the clipboard, then puts the previous clipboard contents back.
    static func readWithCopy(app: NSRunningApplication, completion: @escaping (Selection?) -> Void) {
        let pasteboard = NSPasteboard.general
        let saved = PasteboardSnapshot(pasteboard)
        let before = pasteboard.changeCount
        KeyPresser.press(try! KeyCombo.parse("command c"), target: .session, pid: app.processIdentifier)

        var attempts = 0
        func poll() {
            attempts += 1
            if pasteboard.changeCount != before {
                let text = pasteboard.string(forType: .string)
                saved.restore(to: pasteboard)
                if let text, !text.isEmpty {
                    completion(Selection(text: text, app: app, bounds: nil, isEditable: false, html: nil, readByCopying: true))
                } else {
                    completion(nil)
                }
            } else if attempts < 10 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: poll)
            } else {
                completion(nil)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: poll)
    }

    private static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success, let value else { return nil }
        return value as? T
    }

    /// Accessibility uses top-left origin on the primary screen; Cocoa uses bottom-left.
    static func cocoaRect(fromAX rect: CGRect) -> NSRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: rect.origin.x, y: primaryHeight - rect.origin.y - rect.height, width: rect.width, height: rect.height)
    }
}

/// A copy of everything on a pasteboard, so we can put it back after borrowing it.
struct PasteboardSnapshot {
    private var items: [[NSPasteboard.PasteboardType: Data]] = []

    init(_ pasteboard: NSPasteboard) {
        for item in pasteboard.pasteboardItems ?? [] {
            var entry: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) { entry[type] = data }
            }
            items.append(entry)
        }
    }

    func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        let restored = items.map { entry -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in entry { item.setData(data, forType: type) }
            return item
        }
        if !restored.isEmpty { pasteboard.writeObjects(restored) }
    }
}
