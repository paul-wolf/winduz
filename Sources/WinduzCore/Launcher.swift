import CryptoKit
import Foundation
#if canImport(AppKit)
import AppKit
#endif

public enum Launcher {
    public static let defaultSessionName = "main"

    @discardableResult
    public static func runTmux(_ args: [String]) -> (status: Int32, stdout: String) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        task.arguments = ["tmux"] + args
        let outPipe = Pipe()
        let errPipe = Pipe()
        task.standardOutput = outPipe
        task.standardError = errPipe
        do {
            try task.run()
        } catch {
            NSLog("winduz: tmux spawn failed: \(error)")
            return (-1, "")
        }
        task.waitUntilExit()
        let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        if task.terminationStatus != 0 {
            NSLog("winduz: tmux \(args.joined(separator: " ")) -> \(task.terminationStatus): \(err.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return (task.terminationStatus, out)
    }

    public static func findPane(at path: String) -> String? {
        let (status, out) = runTmux([
            "list-panes", "-a",
            "-F", "#{session_name}:#{window_index}.#{pane_index}\t#{pane_current_path}",
        ])
        guard status == 0 else { return nil }
        for line in out.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2 else { continue }
            if String(parts[1]) == path {
                return String(parts[0])
            }
        }
        return nil
    }

    public static func preferredSession() -> String? {
        let (status, out) = runTmux(["list-sessions", "-F", "#{session_attached}\t#{session_name}"])
        guard status == 0 else { return nil }
        var firstDetached: String?
        for line in out.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let attached = parts[0] != "0"
            let name = String(parts[1])
            if attached { return name }
            if firstDetached == nil { firstDetached = name }
        }
        return firstDetached
    }

    public static func isSessionAttached(_ name: String) -> Bool {
        let (status, out) = runTmux(["list-clients", "-t", name])
        return status == 0 && !out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public static func activateGhostty() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-a", "Ghostty"]
        try? task.run()
    }

    public static func spawnGhostty(tmuxArgs: [String]) {
        guard let script = launchScript(tmuxArgs: tmuxArgs) else { return }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-na", "Ghostty", "--args", "--command=\(script.path)"]
        do {
            try task.run()
        } catch {
            NSLog("winduz: failed to launch Ghostty: \(error)")
        }
    }

    /// A script that execs tmux, so no argument gets misinterpreted by login(1).
    /// `#!/bin/zsh -l` loads the user's PATH (Homebrew etc.) first.
    ///
    /// Scripts are named after their content and never deleted: Ghostty can
    /// run the command long after launch (a slow cold start, or a window it
    /// restores later), and a script removed by then fails with "No such file".
    /// There is one per distinct command, so they don't pile up.
    static func launchScript(tmuxArgs: [String]) -> URL? {
        let tmuxLine = (["tmux"] + tmuxArgs).map(shellQuote).joined(separator: " ")
        let script = "#!/bin/zsh -l\nexec \(tmuxLine)\n"
        let digest = SHA256.hash(data: Data(script.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
        // ~/Library/Caches has no space in its path; Ghostty passes the command through a shell.
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Winduz", isDirectory: true)
        let url = dir.appendingPathComponent("launch-\(digest).sh")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        } catch {
            NSLog("winduz: failed to write launch script: \(error)")
            return nil
        }
        return url
    }

    /// Single-quote for the shell unless the word is plainly safe.
    static func shellQuote(_ word: String) -> String {
        if !word.isEmpty, word.allSatisfy({ $0.isLetter || $0.isNumber || "-_./:=@%+,".contains($0) }) { return word }
        return "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Three-tier launch: focus existing pane, else add window to session, else spawn fresh.
    /// With `inFinder`, show the directory in Finder instead.
    public static func openPath(_ path: String, inFinder: Bool = false) {
        Store.shared.touch(path: path)
        VisitLog.shared.append(path: path)
        if inFinder {
            Finder.open(path)
            return
        }
        if let target = findPane(at: path) {
            NSLog("winduz: openPath pane exists \(target) for \(path)")
            let sessionWindow = target.split(separator: ".").first.map(String.init) ?? target
            runTmux(["select-window", "-t", sessionWindow])
            runTmux(["select-pane", "-t", target])
            activateGhostty()
            return
        }

        if let session = preferredSession() {
            let attached = isSessionAttached(session)
            NSLog("winduz: openPath session=\(session) attached=\(attached) path=\(path)")
            runTmux(["new-window", "-t", "\(session):", "-c", path])
            if attached {
                activateGhostty()
            } else {
                spawnGhostty(tmuxArgs: ["attach", "-t", "\(session):"])
            }
            return
        }

        NSLog("winduz: openPath no session, spawning fresh for \(path)")
        spawnGhostty(tmuxArgs: ["new-session", "-A", "-s", defaultSessionName, "-c", path])
    }
}
