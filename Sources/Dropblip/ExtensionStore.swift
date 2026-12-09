import AppKit
import Combine
import DropblipCore

/// An installed extension and where it lives on disk.
struct InstalledExtension: Identifiable {
    var config: ExtensionConfig
    /// The package folder or snippet file; nil for built-ins.
    var location: URL?
    var isBuiltIn: Bool { location == nil }
    var id: String { config.identifier }
}

struct LoadFailure: Identifiable {
    var name: String
    var error: String
    var id: String { name }
}

/// Loads, installs and removes extensions in ~/Library/Application Support/Dropblip/Extensions.
final class ExtensionStore: ObservableObject {
    static let extensionsFolder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("Dropblip/Extensions", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static let snippetExtensions: Set<String> = ["yaml", "yml", "popcliptxt", "js", "ts"]

    @Published private(set) var installed: [InstalledExtension] = []
    @Published private(set) var loadFailures: [LoadFailure] = []

    // MARK: - Loading

    func reload() {
        var result = BuiltIns.extensions.map { InstalledExtension(config: $0, location: nil) }
        var failures: [LoadFailure] = []
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: Self.extensionsFolder, includingPropertiesForKeys: nil)) ?? []
        for url in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where !url.lastPathComponent.hasPrefix(".") {
            do {
                if url.pathExtension.lowercased() == "popclipext" {
                    result.append(InstalledExtension(config: try ExtensionLoader.loadPackage(at: url), location: url))
                } else if Self.snippetExtensions.contains(url.pathExtension.lowercased()) {
                    let text = try String(contentsOf: url, encoding: .utf8)
                    result.append(InstalledExtension(config: try ExtensionLoader.loadSnippet(text), location: url))
                }
            } catch {
                failures.append(LoadFailure(name: url.lastPathComponent, error: String(describing: error)))
            }
        }
        // Apply the saved order; anything new goes at the end in load order.
        let order = Preferences.extensionOrder
        result.sort { a, b in
            let ia = order.firstIndex(of: a.id) ?? Int.max
            let ib = order.firstIndex(of: b.id) ?? Int.max
            return ia < ib
        }
        installed = result
        loadFailures = failures
    }

    var enabled: [InstalledExtension] {
        let disabled = Preferences.disabledExtensions
        return installed.filter { !disabled.contains($0.id) && !$0.config.hasErrors }
    }

    func setEnabled(_ enabled: Bool, for id: String) {
        var disabled = Preferences.disabledExtensions
        if enabled { disabled.remove(id) } else { disabled.insert(id) }
        Preferences.disabledExtensions = disabled
        objectWillChange.send()
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        var list = installed
        let moving = source.map { list[$0] }
        for i in source.sorted(by: >) { list.remove(at: i) }
        let adjusted = destination - source.filter { $0 < destination }.count
        list.insert(contentsOf: moving, at: adjusted)
        installed = list
        Preferences.extensionOrder = list.map(\.id)
    }

    // MARK: - Options

    /// Current option values as strings, defaults filled in. Secrets come from the Keychain.
    func optionValues(for config: ExtensionConfig) -> [String: String] {
        var values: [String: String] = [:]
        for option in config.options where option.kind != .heading {
            let stored: String?
            if option.kind == .secret || option.kind == .password {
                stored = Keychain.get("\(config.identifier).\(option.identifier)")
            } else {
                stored = Preferences.optionValue(extension: config.identifier, option: option.identifier)
            }
            values[option.identifier] = stored ?? option.defaultValue ?? ""
        }
        return values
    }

    func setOption(_ value: String, option: OptionSpec, config: ExtensionConfig) {
        if option.kind == .secret || option.kind == .password {
            Keychain.set(value, for: "\(config.identifier).\(option.identifier)")
        } else {
            Preferences.setOptionValue(value, extension: config.identifier, option: option.identifier)
        }
        objectWillChange.send()
    }

    // MARK: - Installing

    /// Installs a .popclipext folder, a .popclipextz archive, or a snippet file, after asking.
    func installInteractively(from url: URL) {
        do {
            switch url.pathExtension.lowercased() {
            case "popclipextz":
                let unpacked = try unzip(url)
                guard let package = findPackage(in: unpacked) else {
                    throw InstallError("No .popclipext folder inside \(url.lastPathComponent)")
                }
                try installPackage(package)
            case "popclipext":
                try installPackage(url)
            default:
                if Self.snippetExtensions.contains(url.pathExtension.lowercased()) {
                    installSnippetInteractively(try String(contentsOf: url, encoding: .utf8))
                } else {
                    throw InstallError("\(url.lastPathComponent) isn't a PopClip extension")
                }
            }
        } catch {
            showError(error)
        }
    }

    func installSnippetInteractively(_ text: String) {
        do {
            let config = try ExtensionLoader.loadSnippet(text)
            guard confirmInstall(config) else { return }
            let file = Self.extensionsFolder.appendingPathComponent(safeFileName(config.identifier) + ".popcliptxt")
            try text.write(to: file, atomically: true, encoding: .utf8)
            finishInstall(config)
        } catch {
            showError(error)
        }
    }

    private func installPackage(_ url: URL) throws {
        let config = try ExtensionLoader.loadPackage(at: url)
        guard confirmInstall(config) else { return }
        let destination = Self.extensionsFolder.appendingPathComponent(url.lastPathComponent)
        let fm = FileManager.default
        if destination.standardizedFileURL != url.standardizedFileURL {
            if fm.fileExists(atPath: destination.path) {
                try fm.trashItem(at: destination, resultingItemURL: nil)
            }
            try fm.copyItem(at: url, to: destination)
        }
        finishInstall(config)
    }

    private func finishInstall(_ config: ExtensionConfig) {
        if config.needsTrust { Preferences.trustedExtensions.insert(config.identifier) }
        Preferences.disabledExtensions.remove(config.identifier)
        reload()
    }

    func uninstall(_ ext: InstalledExtension) {
        guard let location = ext.location else { return }
        do {
            try FileManager.default.trashItem(at: location, resultingItemURL: nil)
            Preferences.trustedExtensions.remove(ext.id)
            reload()
        } catch {
            showError(error)
        }
    }

    // MARK: - Helpers

    private func confirmInstall(_ config: ExtensionConfig) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Install “\(config.name)”?"
        var info = "Actions: " + config.actions.map(\.title).joined(separator: ", ")
        if config.needsTrust {
            info += "\n\n⚠️ This extension runs shell scripts or AppleScript on your Mac. Only install it if you trust where it came from."
        }
        let problems = config.diagnostics.filter { $0.severity != .warning }
        if !problems.isEmpty {
            info += "\n\nNot fully supported yet:\n" + problems.prefix(6).map { "• \($0.message)" }.joined(separator: "\n")
        }
        alert.informativeText = info
        alert.addButton(withTitle: "Install")
        alert.addButton(withTitle: "Cancel")
        if config.hasErrors { alert.buttons[0].isEnabled = false }
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func unzip(_ url: URL) throws -> URL {
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("dropblip-unzip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", url.path, dest.path]
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw InstallError("Could not unzip \(url.lastPathComponent)") }
        return dest
    }

    private func findPackage(in folder: URL) -> URL? {
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            if url.pathExtension.lowercased() == "popclipext", !url.path.contains("__MACOSX") { return url }
        }
        return nil
    }

    private func safeFileName(_ s: String) -> String {
        String(s.map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" ? $0 : "_" })
    }

    private func showError(_ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Couldn’t install the extension"
        alert.informativeText = String(describing: error)
        alert.runModal()
    }
}

struct InstallError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
