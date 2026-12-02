import Foundation

public struct HelpItem: Equatable {
    public let key: String
    public let desc: String

    public init(_ key: String, _ desc: String) {
        self.key = key
        self.desc = desc
    }
}

public struct HelpSection {
    public let title: String
    public var detail: String? = nil
    public let items: [HelpItem]
}

/// Single source for the cheat sheet shown by `wz cheat` and the app's help pane.
public enum Help {
    public static func sections() -> [HelpSection] {
        var shell = shellCommands()
        if shell.isEmpty {
            shell = [HelpItem("(none found)", "See \"Shell integration\" in the README for wzcd, wzgo and the chpwd hook")]
        }
        return [
            HelpSection(title: "Shell", detail: abbreviate(zshrcURL.path), items: shell),
            HelpSection(title: "CLI", items: [
                HelpItem("wz", "List favorites"),
                HelpItem("wz ls [--all] [--tab]", "List favorites; --all adds most used projects, --tab prints name<TAB>path"),
                HelpItem("wz add [path] [--name N]", "Add a favorite (defaults to current directory)"),
                HelpItem("wz rm [name|path]", "Remove a favorite (defaults to current directory)"),
                HelpItem("wz open [name|path|dir] [-f]", "Open a favorite or any directory in Ghostty+tmux; -f opens it in Finder"),
                HelpItem("wz touch [name|path]", "Mark a favorite as recently used"),
                HelpItem("wz visit [path]", "Record a visit (used by the chpwd hook)"),
                HelpItem("wz top [-l N] [--tree]", "Top visited directories by frecency; --tree rolls up to git checkouts"),
                HelpItem("wz find <words...>", "Search every visited or noted directory by name, path or note"),
                HelpItem("wz note [dir] [text...]", "Set a note, or with no text generate a description; --ai, --all, --refresh, --clear, --list"),
                HelpItem("wz info [name|dir]", "Visit history for a directory's tree"),
                HelpItem("wz saved [words] [-f] [-c] [--dir]", "Files recently saved under ~; -f reveals the newest in Finder, -c copies its path, --dir prints its folder"),
                HelpItem("wz dedupe [--all]", "Close Finder windows and tabs showing a folder already open in another; --all closes every one"),
                HelpItem("wz cheat", "Show this cheat sheet"),
            ]),
            HelpSection(title: "Window", items: [
                HelpItem("⌘⌥W", "Toggle the window from anywhere"),
                HelpItem("typing", "Search names, paths and notes across all history"),
                HelpItem("↑ / ↓", "Move selection"),
                HelpItem("Enter", "Open selected"),
                HelpItem("⌥Enter / ⌥-click", "Open in Finder instead"),
                HelpItem("Esc", "Clear filter, else hide window"),
                HelpItem("⌘/", "Toggle this help"),
            ]),
            HelpSection(title: "Menu bar", items: [
                HelpItem("typing", "Search all history from the box at the top of the menu"),
                HelpItem("Enter", "Open the top result, or the highlighted one after ↑ / ↓"),
                HelpItem("⌥", "Hold to open in Finder instead (click or Enter)"),
                HelpItem("⌘-click", "Copy the directory's path"),
                HelpItem("Recently Saved", "Click reveals the file in Finder; ⌥-click opens its folder in Ghostty+tmux; ⌘-click copies its path"),
            ]),
            HelpSection(title: "Files", items: [
                HelpItem(abbreviate(Store.shared.fileURL.path), "Favorites"),
                HelpItem(abbreviate(VisitLog.shared.fileURL.path), "Visit log"),
                HelpItem(abbreviate(Notes.shared.fileURL.path), "Notes"),
                HelpItem(abbreviate(SaveLog.shared.fileURL.path), "Recently saved files"),
            ]),
        ]
    }

    public static func render() -> String {
        var out: [String] = []
        for section in sections() {
            if !out.isEmpty { out.append("") }
            out.append(section.title.uppercased() + (section.detail.map { "  \($0)" } ?? ""))
            let width = section.items.map { $0.key.count }.max() ?? 0
            for item in section.items {
                out.append("  \(item.key.padding(toLength: width, withPad: " ", startingAt: 0))  \(item.desc)")
            }
        }
        return out.joined(separator: "\n")
    }

    // MARK: - Shell scan

    public static var zshrcURL: URL {
        let dir = ProcessInfo.processInfo.environment["ZDOTDIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser
        return dir.appendingPathComponent(".zshrc")
    }

    private static let knownShell: [String: String] = [
        "wzcd": "Fuzzy-pick a favorite and cd to it in this shell",
        "wzgo": "Open a favorite in Ghostty+tmux; fuzzy-pick if no argument",
        "_wz_visit": "Record the current directory in the visit log",
        "wzs": "cd to the folder of the newest saved file (optionally matching words)",
    ]

    /// Functions and aliases in the user's zshrc that call `wz`, so the help
    /// reflects what is actually installed rather than what the README suggests.
    public static func shellCommands(rcFile: URL? = nil) -> [HelpItem] {
        guard let content = try? String(contentsOf: rcFile ?? zshrcURL, encoding: .utf8) else { return [] }
        return shellCommands(in: content)
    }

    static func shellCommands(in content: String) -> [HelpItem] {
        var found: [(name: String, comment: String?, body: String)] = []
        var hooks: [String: String] = [:]
        var open: (name: String, comment: String?, body: String)?
        var lastComment: String?

        for raw in content.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)

            if var fn = open {
                if line == "}" {
                    found.append(fn)
                    open = nil
                } else {
                    fn.body += "\n" + line
                    open = fn
                }
                continue
            }

            if let m = match(line, #"^add-zsh-hook\s+(\w+)\s+([\w-]+)"#) {
                hooks[m[2]] = m[1]
            } else if let m = match(line, #"^alias\s+(?:-g\s+)?([\w.-]+)=(.*)$"#) {
                found.append((m[1], lastComment, m[2]))
            } else if let m = match(line, #"^(?:function\s+([\w-]+)\s*(?:\(\))?|([\w-]+)\s*\(\))\s*\{?(.*)$"#) {
                let name = m[1].isEmpty ? m[2] : m[1]
                let rest = m[3]
                if rest.contains("}") {
                    found.append((name, lastComment, rest))  // one-liner
                } else {
                    open = (name, lastComment, rest)
                }
            }

            lastComment = line.hasPrefix("#") && !line.hasPrefix("#!")
                ? String(line.drop(while: { $0 == "#" || $0 == " " }))
                : nil
        }

        var items: [HelpItem] = []
        for entry in found {
            guard let call = match(entry.body, #"(?:^|[^\w./-])wz(?:\s+([a-z]+))?(?![\w-])"#) else { continue }
            var desc = knownShell[entry.name]
                ?? entry.comment
                ?? (call[1].isEmpty ? "Runs wz" : "Runs wz \(call[1])")
            if let hook = hooks[entry.name] {
                desc += hook == "chpwd" ? " on every cd (chpwd hook)" : " (\(hook) hook)"
            }
            let item = HelpItem(entry.name, desc)
            items.removeAll { $0.key == item.key }  // later definitions win, as in the shell
            items.append(item)
        }
        return items
    }

    /// Capture groups of the first match; unmatched optional groups are "".
    private static func match(_ s: String, _ pattern: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            Range(m.range(at: i), in: s).map { String(s[$0]) } ?? ""
        }
    }

    private static func abbreviate(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}
