import AppKit
import Carbon
import DropblipCore

enum ShellRunner {
    static let minimalPath = "/usr/bin:/bin:/usr/sbin:/sbin"
    static let timeout: TimeInterval = 60

    /// Runs a shell script action the way PopClip does:
    /// - inline `shellScript` is piped to the interpreter's stdin;
    /// - `shellScriptFile` is run with the interpreter, directly if it has a `#!` line, or with /bin/sh;
    /// - `login` mode (default) goes through your login shell so PATH and profile apply.
    static func run(source: ScriptSource, interpreter: String?, stdinVariable: String?, mode: ShellMode,
                    variables: ScriptVariables, workingDirectory: URL?, popclipVersion: Int?,
                    completion: @escaping (ActionOutcome) -> Void) {
        var command: [String]
        var stdinText: String?
        let interpreterWords = interpreter.map { $0.split(separator: " ").map(String.init) }

        switch source {
        case .inline(let script):
            command = interpreterWords ?? ["/bin/zsh"]
            stdinText = script
        case .file(let url):
            if let interpreterWords {
                command = interpreterWords + [url.path]
            } else if FileManager.default.isExecutableFile(atPath: url.path), hasShebang(url) {
                command = [url.path]
            } else if url.pathExtension == "sh" || (popclipVersion ?? 0) < 4035 {
                command = ["/bin/sh", url.path]
            } else {
                completion(.failure("Don't know how to run \(url.lastPathComponent): set an interpreter"))
                return
            }
            if let v = stdinVariable { stdinText = variables.value(forPlaceholder: v) ?? "" }
        }

        var env: [String: String]
        let process = Process()
        switch mode {
        case .none:
            env = ["PATH": minimalPath, "HOME": NSHomeDirectory(), "LANG": "en_US.UTF-8"]
            if !command[0].hasPrefix("/") {
                command[0] = resolve(command[0], inPath: minimalPath) ?? command[0]
            }
            process.executableURL = URL(fileURLWithPath: command[0])
            process.arguments = Array(command.dropFirst())
        case .login, .nonlogin:
            env = ProcessInfo.processInfo.environment
            let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
            process.executableURL = URL(fileURLWithPath: shell)
            // `exec "$@"` hands over to the command with arguments passed safely, no quoting needed.
            process.arguments = (mode == .login ? ["-l"] : []) + ["-c", "exec \"$@\"", "dropblip"] + command
        }
        env.merge(variables.values) { _, new in new }
        env["LANG"] = env["LANG"] ?? "en_US.UTF-8"
        process.environment = env
        if let dir = workingDirectory { process.currentDirectoryURL = dir }

        let stdout = Pipe(), stderr = Pipe(), stdin = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        process.standardInput = stdin

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try process.run()
            } catch {
                DispatchQueue.main.async { completion(.failure("Could not start script: \(error.localizedDescription)")) }
                return
            }
            if let stdinText { stdin.fileHandleForWriting.write(Data(stdinText.utf8)) }
            try? stdin.fileHandleForWriting.close()

            let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)

            // Read before waiting so a large output can't fill the pipe and block the script.
            let outData = stdout.fileHandleForReading.readDataToEndOfFile()
            let errData = stderr.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            killer.cancel()

            let out = String(decoding: outData, as: UTF8.self)
            let err = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            let outcome: ActionOutcome
            switch process.terminationStatus {
            case 0: outcome = .success(out)
            case 2: outcome = .settingsRequired(err.isEmpty ? nil : err)
            default: outcome = .failure(err.isEmpty ? "Script failed (exit \(process.terminationStatus))" : err)
            }
            DispatchQueue.main.async { completion(outcome) }
        }
    }

    /// Runs a Shortcuts shortcut with the text as input, returning its text output.
    static func runShortcut(name: String, input: String, completion: @escaping (ActionOutcome) -> Void) {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dropblip-\(UUID().uuidString)")
        let inFile = tmp.appendingPathExtension("in.txt")
        let outFile = tmp.appendingPathExtension("out.txt")
        do { try input.write(to: inFile, atomically: true, encoding: .utf8) } catch {
            completion(.failure(error.localizedDescription)); return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        process.arguments = ["run", name, "--input-path", inFile.path, "--output-path", outFile.path]
        let stderr = Pipe()
        process.standardError = stderr
        process.terminationHandler = { p in
            let out = try? String(contentsOf: outFile, encoding: .utf8)
            let err = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            try? FileManager.default.removeItem(at: inFile)
            try? FileManager.default.removeItem(at: outFile)
            DispatchQueue.main.async {
                completion(p.terminationStatus == 0 ? .success(out) : .failure(err.isEmpty ? "Shortcut failed" : err))
            }
        }
        do { try process.run() } catch { completion(.failure(error.localizedDescription)) }
    }

    private static func hasShebang(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return handle.readData(ofLength: 2) == Data("#!".utf8)
    }

    private static func resolve(_ name: String, inPath path: String) -> String? {
        for dir in path.split(separator: ":") {
            let candidate = "\(dir)/\(name)"
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }
}

enum AppleScriptRunner {
    /// Runs inline AppleScript with `{popclip …}` placeholders filled, or calls a handler with parameters.
    static func run(source: ScriptSource, handler: String?, parameters: [String], variables: ScriptVariables,
                    completion: @escaping (ActionOutcome) -> Void) {
        let script: NSAppleScript?
        switch source {
        case .inline(let text):
            script = NSAppleScript(source: variables.fill(text, transform: ScriptVariables.appleScriptEscape))
        case .file(let url):
            if url.pathExtension.lowercased() == "scpt" {
                script = NSAppleScript(contentsOf: url, error: nil)
            } else if let text = try? String(contentsOf: url, encoding: .utf8) {
                // Plain-text script files get the same placeholder filling, unless we call a handler.
                script = NSAppleScript(source: handler == nil ? variables.fill(text, transform: ScriptVariables.appleScriptEscape) : text)
            } else {
                script = nil
            }
        }
        guard let script else { completion(.failure("Could not load AppleScript")); return }

        var error: NSDictionary?
        let result: NSAppleEventDescriptor
        if let handler {
            let event = NSAppleEventDescriptor(eventClass: AEEventClass(kASAppleScriptSuite),
                                               eventID: AEEventID(kASSubroutineEvent),
                                               targetDescriptor: nil,
                                               returnID: AEReturnID(kAutoGenerateReturnID),
                                               transactionID: AETransactionID(kAnyTransactionID))
            event.setDescriptor(NSAppleEventDescriptor(string: handler.lowercased()), forKeyword: AEKeyword(keyASSubroutineName))
            let list = NSAppleEventDescriptor.list()
            for (i, p) in parameters.enumerated() {
                list.insert(NSAppleEventDescriptor(string: variables.value(forParameter: p)), at: i + 1)
            }
            event.setDescriptor(list, forKeyword: AEKeyword(keyDirectObject))
            result = script.executeAppleEvent(event, error: &error)
        } else {
            result = script.executeAndReturnError(&error)
        }
        if let error {
            let number = error[NSAppleScript.errorNumber] as? Int ?? 0
            let message = error[NSAppleScript.errorMessage] as? String ?? "AppleScript error \(number)"
            completion(number == 502 ? .settingsRequired(message) : .failure(message))
        } else {
            completion(.success(result.stringValue))
        }
    }
}
