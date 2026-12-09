import AppKit

/// Watches global mouse and keyboard events for gestures that usually select text:
/// a drag, a double or triple click, a Shift-click, or Shift with arrow keys.
final class SelectionWatcher {
    enum Trigger {
        case possibleSelection(mouseLocation: NSPoint)
        case dismiss
    }

    private let handler: (Trigger) -> Void
    private var monitors: [Any] = []
    private var mouseDownLocation: NSPoint?
    private var pending: DispatchWorkItem?

    init(handler: @escaping (Trigger) -> Void) {
        self.handler = handler
    }

    func start() {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .keyDown, .keyUp, .scrollWheel, .rightMouseDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] in self?.handle($0) }) {
            monitors.append(m)
        }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    func resetDragState() {
        mouseDownLocation = nil
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            mouseDownLocation = NSEvent.mouseLocation
            pending?.cancel()
            handler(.dismiss)
        case .leftMouseUp:
            let up = NSEvent.mouseLocation
            let dragged: Bool
            if let down = mouseDownLocation {
                dragged = hypot(up.x - down.x, up.y - down.y) > 5
            } else {
                dragged = false
            }
            mouseDownLocation = nil
            let multiClick = event.clickCount >= 2
            let shiftClick = event.modifierFlags.contains(.shift)
            if dragged || multiClick || shiftClick {
                // Give the app a moment to update its selection (double-click word selection is async in some apps).
                schedule(after: multiClick ? 0.15 : 0.05, location: up)
            }
        case .keyDown:
            pending?.cancel()
            handler(.dismiss)
        case .keyUp:
            // Shift + arrow selection: check once the keys settle.
            let arrows: Set<UInt16> = [0x7B, 0x7C, 0x7D, 0x7E]
            if event.modifierFlags.contains(.shift), arrows.contains(event.keyCode) {
                schedule(after: 0.4, location: NSEvent.mouseLocation)
            }
        case .scrollWheel, .rightMouseDown:
            handler(.dismiss)
        default:
            break
        }
    }

    private func schedule(after delay: TimeInterval, location: NSPoint) {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.handler(.possibleSelection(mouseLocation: location)) }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}
