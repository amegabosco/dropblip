import AppKit
import DropblipCore
import SwiftUI

/// One button in the popup.
struct PopupItem: Identifiable {
    let id = UUID()
    let title: String
    let icon: NSImage?
    let ext: ExtensionConfig
    let action: ActionSpec
    let input: MatchedInput
    var hasSubmenu: Bool { !action.submenu.isEmpty }
}

final class PopupModel: ObservableObject {
    enum Mode {
        case actions([PopupItem])
        case text(String)
        case status(Bool)
    }
    @Published var mode: Mode = .actions([])
    @Published var canGoBack = false
}

/// A borderless panel that shows above the selection without taking focus from the app you're in.
final class PopupPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .popUpMenu
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Lets the first click on a button work even though the panel never becomes key.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class PopupController {
    private let store: ExtensionStore
    private let runner = ActionRunner()
    private let panel = PopupPanel()
    private let model = PopupModel()
    private var hosting: FirstMouseHostingView<PopupView>!
    private var selection: Selection?
    private var anchor: NSRect = .zero
    private var menuStack: [[PopupItem]] = []
    private var hideTimer: Timer?
    var onDismiss: (() -> Void)?

    init(store: ExtensionStore) {
        self.store = store
        runner.popup = self
        hosting = FirstMouseHostingView(rootView: PopupView(model: model,
                                                    onSelect: { [weak self] in self?.select($0) },
                                                    onBack: { [weak self] in self?.goBack() }))
        panel.contentView = hosting
    }

    // MARK: - Showing

    func show(for selection: Selection, mouseLocation: NSPoint) {
        let items = matchingItems(for: selection)
        guard !items.isEmpty else { dismiss(); return }
        self.selection = selection
        anchor = selection.bounds ?? NSRect(x: mouseLocation.x, y: mouseLocation.y + 4, width: 0, height: 0)
        menuStack = [items]
        display(.actions(items))
    }

    func reshowForCurrentSelection() {
        guard let previous = selection else { return }
        SelectionReader.read(from: previous.app) { [weak self] sel in
            guard let self, let sel else { return }
            self.show(for: sel, mouseLocation: NSPoint(x: self.anchor.midX, y: self.anchor.maxY))
        }
    }

    func dismiss() {
        hideTimer?.invalidate()
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        menuStack = []
        onDismiss?()
    }

    func showText(_ text: String) {
        display(.text(text))
        scheduleHide(after: 4)
    }

    func flashStatus(success: Bool) {
        display(.status(success))
        scheduleHide(after: 0.7)
    }

    private func display(_ mode: PopupModel.Mode) {
        hideTimer?.invalidate()
        model.mode = mode
        model.canGoBack = menuStack.count > 1
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        panel.setFrame(frame(for: size), display: true)
        panel.orderFrontRegardless()
    }

    private func scheduleHide(after seconds: TimeInterval) {
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in self?.dismiss() }
    }

    /// Centred above the selection, or below it if there's no room, kept on screen.
    private func frame(for size: NSSize) -> NSRect {
        let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: anchor.midX, y: anchor.midY)) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        var origin = NSPoint(x: anchor.midX - size.width / 2, y: anchor.maxY + 6)
        if origin.y + size.height > visible.maxY { origin.y = anchor.minY - size.height - 6 }
        origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - size.width - 4)
        origin.y = min(max(origin.y, visible.minY + 4), visible.maxY - size.height - 4)
        return NSRect(origin: origin, size: size)
    }

    // MARK: - Matching

    private func matchingItems(for selection: Selection) -> [PopupItem] {
        let context = selection.context
        var items: [PopupItem] = []
        for installed in store.enabled {
            let config = installed.config
            let options = store.optionValues(for: config)
            for action in config.actions {
                if case .builtin("install-snippet") = action.kind, !SnippetParser.isSnippet(selection.text) { continue }
                guard let input = ActionMatcher.match(action, context: context, options: options) else { continue }
                items.append(item(action, config: config, input: input))
            }
        }
        // A snippet selection shows Install first; everything else keeps the configured order.
        return items
    }

    private func item(_ action: ActionSpec, config: ExtensionConfig, input: MatchedInput) -> PopupItem {
        let showText = config.showAs == "text"
        let icon = showText ? nil : IconRenderer.image(for: action.icon, packageURL: config.packageURL)
        return PopupItem(title: action.title, icon: icon, ext: config, action: action, input: input)
    }

    // MARK: - Clicking

    private func select(_ item: PopupItem) {
        guard let selection else { return }
        let modifiers = NSEvent.modifierFlags
        if item.hasSubmenu {
            let options = store.optionValues(for: item.ext)
            let children = item.action.submenu.compactMap { child -> PopupItem? in
                guard let input = ActionMatcher.match(child, context: selection.context, options: options) else { return nil }
                return self.item(child, config: item.ext, input: input)
            }
            guard !children.isEmpty else { return }
            menuStack.append(children)
            display(.actions(children))
            return
        }
        if !item.action.stayVisible { panel.orderOut(nil) }
        let invocation = ActionInvocation(ext: item.ext, action: item.action, input: item.input, selection: selection,
                                          options: store.optionValues(for: item.ext), modifiers: modifiers)
        runner.run(invocation) { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .success:
                if !item.action.stayVisible && !self.panel.isVisible { self.onDismiss?() }
            case .failure(let message):
                NSLog("Dropblip: \(item.ext.name) / \(item.action.title) failed: \(message)")
                self.flashStatus(success: false)
                if !message.isEmpty { self.showText("⚠︎ " + message) }
            case .settingsRequired:
                (NSApp.delegate as? AppDelegate)?.openSettings()
            }
        }
    }

    private func goBack() {
        guard menuStack.count > 1 else { return }
        menuStack.removeLast()
        display(.actions(menuStack.last ?? []))
    }
}

// MARK: - SwiftUI

struct PopupView: View {
    @ObservedObject var model: PopupModel
    let onSelect: (PopupItem) -> Void
    let onBack: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            switch model.mode {
            case .actions(let items):
                if model.canGoBack {
                    PopupButton(label: AnyView(Image(systemName: "chevron.left")), help: "Back", action: onBack)
                    Divider().frame(height: 18).overlay(Color.white.opacity(0.25))
                }
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Divider().frame(height: 18).overlay(Color.white.opacity(0.25)) }
                    PopupButton(label: label(for: item), help: item.icon == nil ? nil : item.title) { onSelect(item) }
                }
            case .text(let text):
                Text(text)
                    .font(.system(size: 13))
                    .lineLimit(4)
                    .frame(maxWidth: 360, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
            case .status(let ok):
                Image(systemName: ok ? "checkmark" : "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
            }
        }
        .foregroundStyle(.white)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.85)))
        .fixedSize()
    }

    private func label(for item: PopupItem) -> AnyView {
        var view: AnyView
        if let icon = item.icon {
            view = AnyView(Image(nsImage: icon).renderingMode(icon.isTemplate ? .template : .original))
        } else {
            view = AnyView(Text(item.title).font(.system(size: 13, weight: .medium)).lineLimit(1))
        }
        if item.hasSubmenu {
            let base = view
            view = AnyView(HStack(spacing: 3) { base; Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)) })
        }
        return view
    }
}

struct PopupButton: View {
    let label: AnyView
    let help: String?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            label
                .padding(.horizontal, 10)
                .frame(minWidth: 30, minHeight: 30)
                .background(hovering ? Color.white.opacity(0.18) : Color.clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help ?? "")
    }
}
