import DropblipCore
import Foundation

// Usage: dropblip-lint <folder-or-extension> [...]
// Loads every .popclipext folder (and snippet file) it finds and reports what Dropblip
// can't handle yet, plus a compatibility summary.

let args = Array(CommandLine.arguments.dropFirst())
let verbose = args.contains("-v")
let paths = args.filter { $0 != "-v" }
if paths.isEmpty {
    print("usage: dropblip-lint [-v] <folder or .popclipext or snippet file> ...")
    exit(64)
}

struct Totals {
    var extensions = 0
    var loaded = 0
    var clean = 0
    var actionsByType: [String: Int] = [:]
    var unsupported: [String: Int] = [:]
}
var totals = Totals()
let fm = FileManager.default

func report(_ name: String, _ result: Result<ExtensionConfig, Error>) {
    totals.extensions += 1
    switch result {
    case .failure(let error):
        print("✗ \(name): \(error)")
    case .success(let config):
        if config.hasErrors {
            print("✗ \(name)")
        } else {
            totals.loaded += 1
            if config.diagnostics.isEmpty { totals.clean += 1 }
            if verbose || !config.diagnostics.isEmpty {
                print("\(config.diagnostics.isEmpty ? "✓" : "~") \(name) (\(config.actions.count) actions)")
            }
        }
        for d in config.diagnostics {
            print("    \(d)")
            if d.severity == .unsupported {
                let key = d.message.components(separatedBy: ": ").last ?? d.message
                totals.unsupported[key, default: 0] += 1
            }
        }
        func count(_ a: ActionSpec) {
            totals.actionsByType[a.kind.typeName, default: 0] += 1
            a.submenu.forEach(count)
        }
        config.actions.forEach(count)
    }
}

func visit(_ url: URL) {
    var isDir: ObjCBool = false
    guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
        print("✗ \(url.path): not found")
        return
    }
    if isDir.boolValue {
        if url.pathExtension.lowercased() == "popclipext" {
            report(url.lastPathComponent, Result { try ExtensionLoader.loadPackage(at: url) })
            return
        }
        let children = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
        for child in children.sorted(by: { $0.path < $1.path }) where !child.lastPathComponent.hasPrefix(".") {
            visit(child)
        }
        return
    }
    let ext = url.pathExtension.lowercased()
    if ["yaml", "popcliptxt", "js", "ts"].contains(ext),
       let text = try? String(contentsOf: url, encoding: .utf8), SnippetParser.isSnippet(text) {
        report(url.lastPathComponent, Result { try ExtensionLoader.loadSnippet(text) })
    }
}

for p in paths { visit(URL(fileURLWithPath: p)) }

print("")
print("Extensions found: \(totals.extensions)")
if totals.extensions > 0 {
    let pct = Double(totals.loaded) / Double(totals.extensions) * 100
    print(String(format: "Loaded without errors: %ld (%.0f%%), with no warnings at all: %ld", totals.loaded, pct, totals.clean))
}
print("Actions by type:")
for (k, v) in totals.actionsByType.sorted(by: { $0.value > $1.value }) { print("  \(k): \(v)") }
if !totals.unsupported.isEmpty {
    print("Not supported yet:")
    for (k, v) in totals.unsupported.sorted(by: { $0.value > $1.value }).prefix(25) { print("  \(v)× \(k)") }
}
