import Foundation

public enum Finder {
    public struct ScriptError: Error, CustomStringConvertible {
        public let number: Int
        public let message: String

        public var description: String {
            // -1743: the user (or nobody, yet) allowed this app to control Finder.
            if number == -1743 {
                return "not allowed to control Finder — enable it in System Settings ▸ Privacy & Security ▸ Automation"
            }
            return "\(message) (\(number))"
        }
    }

    /// Show a directory in Finder. Finder brings an existing window (or tab)
    /// for it forward rather than opening another.
    public static func open(_ path: String) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-a", "Finder", path]
        do {
            try task.run()
        } catch {
            NSLog("winduz: failed to open Finder at \(path): \(error)")
        }
    }

    /// Open the file's folder in Finder with the file selected.
    public static func reveal(_ path: String) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-R", path]
        do {
            try task.run()
        } catch {
            NSLog("winduz: failed to reveal \(path) in Finder: \(error)")
        }
    }

    /// Close every Finder window or tab showing a folder that a window further
    /// to the front already shows. Windows without a folder (Recents, search
    /// results) are left alone. Returns how many were closed.
    @discardableResult
    public static func closeDuplicateWindows() throws -> Int {
        let source = """
        tell application "Finder"
            set seen to {}
            set closed to 0
            repeat with w in (get every Finder window)
                try
                    set p to POSIX path of (target of w as alias)
                on error
                    set p to missing value
                end try
                if p is not missing value then
                    if seen contains p then
                        close w
                        set closed to closed + 1
                    else
                        set end of seen to p
                    end if
                end if
            end repeat
            return closed
        end tell
        """
        return try run(source)
    }

    /// Close every Finder window and tab. Returns how many were closed.
    @discardableResult
    public static func closeAllWindows() throws -> Int {
        try run("""
        tell application "Finder"
            set n to count of Finder windows
            close every Finder window
            return n
        end tell
        """)
    }

    /// Run an AppleScript that returns an integer.
    private static func run(_ source: String) throws -> Int {
        var info: NSDictionary?
        guard let result = NSAppleScript(source: source)?.executeAndReturnError(&info) else {
            throw ScriptError(
                number: info?[NSAppleScript.errorNumber] as? Int ?? 0,
                message: info?[NSAppleScript.errorMessage] as? String ?? "AppleScript failed"
            )
        }
        return Int(result.int32Value)
    }
}
