import AppKit
import CoreGraphics
import DropblipCore

enum KeyPresser {
    static func press(_ combo: KeyCombo, target: KeyComboTarget, pid: pid_t?) {
        let source = CGEventSource(stateID: target == .hid ? .hidSystemState : .combinedSessionState)
        // Keep the user's physically held modifiers from leaking into our combo.
        source?.setLocalEventsFilterDuringSuppressionState([.permitLocalMouseEvents, .permitSystemDefinedEvents],
                                                            state: .eventSuppressionStateSuppressionInterval)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: combo.keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: combo.keyCode, keyDown: false) else { return }
        let flags = CGEventFlags(rawValue: UInt64(combo.modifiers.rawValue))
        down.flags = flags
        up.flags = flags
        switch target {
        case .app:
            if let pid {
                down.postToPid(pid)
                up.postToPid(pid)
            }
        case .hid:
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        case .session:
            down.post(tap: .cgSessionEventTap)
            up.post(tap: .cgSessionEventTap)
        }
    }

    /// Runs a list of combos and `wait` steps, calling `completion` when done.
    static func run(_ steps: [KeyStep], target: KeyComboTarget, pid: pid_t?, completion: @escaping () -> Void) {
        var remaining = steps[...]
        func next() {
            guard let step = remaining.popFirst() else { completion(); return }
            switch step {
            case .press(let combo):
                press(combo, target: target, pid: pid)
                // A short gap helps apps that process key events asynchronously.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: next)
            case .wait(let ms):
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms), execute: next)
            }
        }
        next()
    }
}
