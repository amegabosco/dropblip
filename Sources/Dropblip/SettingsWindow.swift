import AppKit
import ApplicationServices
import DropblipCore
import SwiftUI

final class SettingsWindowController: NSWindowController {
    convenience init(store: ExtensionStore) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 520),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = "Dropblip Settings"
        window.contentView = NSHostingView(rootView: SettingsView(store: store))
        window.center()
        window.isReleasedWhenClosed = false
        self.init(window: window)
    }
}

struct SettingsView: View {
    @ObservedObject var store: ExtensionStore
    @State private var selection: String? = "general"

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Label("General", systemImage: "gearshape").tag("general")
                Section("Extensions (drag to reorder)") {
                    ForEach(store.installed) { ext in
                        ExtensionRow(ext: ext, store: store).tag(ext.id)
                    }
                    .onMove { store.move(fromOffsets: $0, toOffset: $1) }
                }
                if !store.loadFailures.isEmpty {
                    Section("Failed to load") {
                        ForEach(store.loadFailures) { failure in
                            VStack(alignment: .leading) {
                                Text(failure.name)
                                Text(failure.error).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 240, ideal: 280)
        } detail: {
            if selection == "general" || selection == nil {
                GeneralSettings()
            } else if let ext = store.installed.first(where: { $0.id == selection }) {
                ExtensionDetail(ext: ext, store: store)
            }
        }
    }
}

struct ExtensionRow: View {
    let ext: InstalledExtension
    @ObservedObject var store: ExtensionStore

    var body: some View {
        HStack {
            Toggle("", isOn: Binding(
                get: { !Preferences.disabledExtensions.contains(ext.id) },
                set: { store.setEnabled($0, for: ext.id) }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)
            if let icon = IconRenderer.image(for: ext.config.icon ?? ext.config.actions.first?.icon, packageURL: ext.config.packageURL) {
                Image(nsImage: icon).renderingMode(icon.isTemplate ? .template : .original)
            }
            Text(ext.config.name)
            Spacer()
            if ext.config.hasErrors {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            } else if ext.config.diagnostics.contains(where: { $0.severity == .unsupported }) {
                Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
            }
            if ext.isBuiltIn { Text("built-in").font(.caption).foregroundStyle(.secondary) }
        }
    }
}

struct ExtensionDetail: View {
    let ext: InstalledExtension
    @ObservedObject var store: ExtensionStore

    var body: some View {
        Form {
            Section {
                LabeledContent("Name", value: ext.config.name)
                LabeledContent("Identifier", value: ext.config.identifier)
                if let d = ext.config.description { Text(d).foregroundStyle(.secondary) }
                LabeledContent("Actions", value: ext.config.actions.map { "\($0.title) (\($0.kind.typeName))" }.joined(separator: ", "))
                if let location = ext.location {
                    LabeledContent("Location") {
                        Button(location.lastPathComponent) { NSWorkspace.shared.activateFileViewerSelecting([location]) }
                            .buttonStyle(.link)
                    }
                }
            }
            if !ext.config.options.isEmpty {
                Section("Options") {
                    ForEach(ext.config.options.filter { !$0.hidden }, id: \.identifier) { option in
                        OptionField(option: option, config: ext.config, store: store)
                    }
                }
            }
            if !ext.config.diagnostics.isEmpty {
                Section("Compatibility notes") {
                    ForEach(Array(ext.config.diagnostics.enumerated()), id: \.offset) { _, d in
                        Text("\(d.severity.rawValue): \(d.message)").font(.callout)
                    }
                }
            }
            if !ext.isBuiltIn {
                Section {
                    Button("Uninstall", role: .destructive) { store.uninstall(ext) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct OptionField: View {
    let option: OptionSpec
    let config: ExtensionConfig
    @ObservedObject var store: ExtensionStore

    private var value: Binding<String> {
        Binding(
            get: { store.optionValues(for: config)[option.identifier] ?? "" },
            set: { store.setOption($0, option: option, config: config) }
        )
    }

    var body: some View {
        switch option.kind {
        case .heading:
            Text(option.label).font(.headline)
        case .boolean:
            Toggle(option.label, isOn: Binding(get: { value.wrappedValue == "1" }, set: { value.wrappedValue = $0 ? "1" : "0" }))
        case .multiple:
            Picker(option.label, selection: value) {
                ForEach(Array(option.values.enumerated()), id: \.offset) { i, v in
                    Text(i < option.valueLabels.count ? option.valueLabels[i] : v).tag(v)
                }
            }
        case .secret, .password:
            SecureField(option.label, text: value)
        case .string, .unknown:
            TextField(option.label, text: value)
        }
    }
}

struct GeneralSettings: View {
    @State private var trusted = AXIsProcessTrusted()
    @State private var excluded = Preferences.excludedApps.joined(separator: ", ")
    @State private var fallback = Preferences.copyFallbackApps.joined(separator: ", ")

    var body: some View {
        Form {
            Section("Permissions") {
                HStack {
                    Image(systemName: trusted ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(trusted ? .green : .red)
                    Text(trusted ? "Accessibility access granted" : "Dropblip needs Accessibility access to read selections")
                    Spacer()
                    if !trusted {
                        Button("Open System Settings") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                        }
                    }
                }
            }
            Section("Apps") {
                TextField("Never show in (bundle IDs, comma separated)", text: $excluded)
                    .onSubmit { Preferences.excludedApps = split(excluded) }
                TextField("Read selection with ⌘C in (bundle IDs)", text: $fallback)
                    .onSubmit { Preferences.copyFallbackApps = split(fallback) }
                Text("Press Return to save. Some apps (Terminal, VS Code) don't expose selected text to Accessibility, so Dropblip copies it instead and restores your clipboard.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Extensions folder") {
                Button("Open in Finder") { NSWorkspace.shared.open(ExtensionStore.extensionsFolder) }
            }
        }
        .formStyle(.grouped)
        .onAppear { trusted = AXIsProcessTrusted() }
    }

    private func split(_ s: String) -> [String] {
        s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}
