import AppKit
import ApplicationServices
import DropblipCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    let store = ExtensionStore()
    private(set) lazy var popup = PopupController(store: store)
    private lazy var watcher = SelectionWatcher { [weak self] trigger in self?.selectionMayHaveChanged(trigger) }
    private var settingsWindow: SettingsWindowController?
    private var enabledMenuItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpStatusItem()
        store.reload()
        ensureAccessibilityPermission()
        watcher.start()
        popup.onDismiss = { [weak self] in self?.watcher.resetDragState() }
    }

    /// Double-clicking a .popclipext / .popclipextz, or dropping one on the app, installs it.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { store.installInteractively(from: url) }
    }

    // MARK: - Selection

    private func selectionMayHaveChanged(_ trigger: SelectionWatcher.Trigger) {
        guard Preferences.isEnabled else { return }
        switch trigger {
        case .dismiss:
            popup.dismiss()
        case .possibleSelection(let mouseLocation):
            guard let frontmost = NSWorkspace.shared.frontmostApplication,
                  frontmost.bundleIdentifier != Bundle.main.bundleIdentifier,
                  !Preferences.excludedApps.contains(frontmost.bundleIdentifier ?? "") else { return }
            SelectionReader.read(from: frontmost) { [weak self] selection in
                guard let self, let selection, !selection.text.isEmpty else { return }
                self.popup.show(for: selection, mouseLocation: mouseLocation)
            }
        }
    }

    // MARK: - Permissions

    private func ensureAccessibilityPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            // macOS shows its own prompt; we poll so the app starts working once permission is granted.
            Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { timer in
                if AXIsProcessTrusted() { timer.invalidate() }
            }
        }
    }

    // MARK: - Menu bar

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "text.cursor", accessibilityDescription: "Dropblip")
        let menu = NSMenu()
        enabledMenuItem = NSMenuItem(title: "Enabled", action: #selector(toggleEnabled), keyEquivalent: "")
        enabledMenuItem.state = Preferences.isEnabled ? .on : .off
        menu.addItem(enabledMenuItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem(title: "Install Extension…", action: #selector(installExtension), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Open Extensions Folder", action: #selector(openExtensionsFolder), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Reload Extensions", action: #selector(reloadExtensions), keyEquivalent: "r"))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Dropblip", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        for item in menu.items where item.action != #selector(NSApplication.terminate(_:)) { item.target = self }
        statusItem.menu = menu
    }

    @objc private func toggleEnabled() {
        Preferences.isEnabled.toggle()
        enabledMenuItem.state = Preferences.isEnabled ? .on : .off
        if !Preferences.isEnabled { popup.dismiss() }
    }

    @objc func openSettings() {
        if settingsWindow == nil { settingsWindow = SettingsWindowController(store: store) }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.showWindow(nil)
        settingsWindow?.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func installExtension() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.message = "Choose PopClip extensions (.popclipext, .popclipextz) or snippet files"
        if panel.runModal() == .OK {
            for url in panel.urls { store.installInteractively(from: url) }
        }
    }

    @objc private func openExtensionsFolder() {
        NSWorkspace.shared.open(ExtensionStore.extensionsFolder)
    }

    @objc private func reloadExtensions() {
        store.reload()
    }
}
