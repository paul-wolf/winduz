import ArgumentParser
import Foundation
import WinduzCore

func absolutePath(_ input: String) -> String {
    let expanded = (input as NSString).expandingTildeInPath
    if expanded.hasPrefix("/") {
        return (expanded as NSString).standardizingPath
    }
    let cwd = FileManager.default.currentDirectoryPath
    return ((cwd as NSString).appendingPathComponent(expanded) as NSString).standardizingPath
}

func tilde(_ path: String) -> String {
    (path as NSString).abbreviatingWithTildeInPath
}

struct Winduz: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "wz",
        abstract: "Manage Winduz favorites and open directories in Ghostty+tmux or Finder.",
        discussion: "Run `wz cheat` for shell functions and keyboard shortcuts too.",
        subcommands: [Add.self, List.self, Remove.self, Open.self, Touch.self, Visit.self, Top.self, Find.self, Info.self, Note.self, Saved.self, Dedupe.self, Cheat.self],
        defaultSubcommand: List.self
    )
}

extension Winduz {
    struct Add: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Add a favorite (defaults to current directory).")

        @Argument(help: "Directory path. Defaults to current directory.")
        var path: String?

        @Option(name: .shortAndLong, help: "Display name. Defaults to last path component.")
        var name: String?

        func run() throws {
            let resolved = absolutePath(path ?? FileManager.default.currentDirectoryPath)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: resolved, isDirectory: &isDir), isDir.boolValue else {
                throw ValidationError("not a directory: \(resolved)")
            }
            let displayName = name ?? (resolved as NSString).lastPathComponent
            let fav = try Store.shared.add(name: displayName, path: resolved)
            print("added \(fav.name) → \(fav.path)")
        }
    }

    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(commandName: "ls", abstract: "List favorites.")

        @Flag(name: .long, help: "Output as tab-separated name<TAB>path (for piping to fzf/awk).")
        var tab: Bool = false

        @Flag(name: .long, help: "The menu's list instead: favorites plus your most used projects, best first.")
        var all: Bool = false

        func run() {
            if all {
                for entry in Ranker.unifiedList() {
                    if tab {
                        print("\(entry.name)\t\(entry.path)")
                    } else {
                        print("\(entry.isFavorite ? "★" : " ") \(tilde(entry.path))\(entry.note.map { "  — \($0)" } ?? "")")
                    }
                }
                return
            }
            let favs = Store.shared.load()
            if favs.isEmpty {
                if !tab { print("(no favorites)") }
                return
            }
            if tab {
                for fav in favs { print("\(fav.name)\t\(fav.path)") }
            } else {
                let width = favs.map { $0.name.count }.max() ?? 0
                for fav in favs {
                    print("\(fav.name.padding(toLength: width, withPad: " ", startingAt: 0))  \(fav.path)")
                }
            }
        }
    }

    struct Remove: ParsableCommand {
        static let configuration = CommandConfiguration(commandName: "rm", abstract: "Remove a favorite by name or path.")

        @Argument(help: "Name or path of favorite to remove. Defaults to current directory.")
        var query: String?

        func run() throws {
            let target = query ?? FileManager.default.currentDirectoryPath
            guard Store.shared.find(matching: target) != nil else {
                throw ValidationError("no favorite named or at '\(target)'; `wz ls` shows them")
            }
            let removed = try Store.shared.remove(matching: target)
            print("removed \(removed.name) → \(removed.path)")
        }
    }

    struct Touch: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Mark a favorite as recently used (updates ordering).")

        @Argument(help: "Favorite name or path. Defaults to current directory.")
        var query: String?

        func run() {
            let query = query ?? FileManager.default.currentDirectoryPath
            if let fav = Store.shared.find(matching: query) {
                Store.shared.touch(path: fav.path)
            } else {
                Store.shared.touch(path: absolutePath(query))
            }
        }
    }

    struct Open: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Open a favorite (or arbitrary path) in Ghostty+tmux or Finder.")

        @Argument(help: "Favorite name, favorite path, or arbitrary directory path. Defaults to current directory.")
        var query: String?

        @Flag(name: .shortAndLong, help: "Open in Finder instead of Ghostty+tmux.")
        var finder: Bool = false

        func run() throws {
            let query = query ?? FileManager.default.currentDirectoryPath
            let path: String
            if let fav = Store.shared.find(matching: query) {
                path = fav.path
            } else {
                let resolved = absolutePath(query)
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: resolved, isDirectory: &isDir), isDir.boolValue else {
                    throw ValidationError("no favorite '\(query)' and not a directory: \(resolved)")
                }
                path = resolved
            }
            Launcher.openPath(path, inFinder: finder)
        }
    }

    struct Saved: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "List files recently saved anywhere under ~, newest first.",
            discussion: """
                Recorded by the menu bar app while it runs: any file written outside \
                ~/Library, dot-directories and git checkouts (iCloud Drive and other \
                cloud folders count). Example: wz saved -f pdf
                """
        )

        @Argument(help: "Only files whose path contains all of these words (case-insensitive).")
        var words: [String] = []

        @Option(name: .shortAndLong, help: "Max entries to list.")
        var limit: Int = 15

        @Flag(name: .shortAndLong, help: "Reveal the newest match in Finder.")
        var finder: Bool = false

        @Flag(name: .shortAndLong, help: "Copy the newest match's path to the clipboard.")
        var copy: Bool = false

        @Flag(name: .long, help: "Print the newest match's folder (for cd \"$(wz saved --dir)\").")
        var dir: Bool = false

        func run() throws {
            let needles = words.map { $0.lowercased() }
            let matches = SaveLog.shared.recent(limit: 500)
                .filter { save in needles.allSatisfy { save.path.lowercased().contains($0) } }
            guard let newest = matches.first else {
                if dir || finder || copy { throw ValidationError("no recently saved file\(needles.isEmpty ? "" : " matches")") }
                print(needles.isEmpty ? "(no saves recorded — is the Winduz menu bar app running?)" : "(no match)")
                return
            }
            if finder { Finder.reveal(newest.path) }
            if copy {
                Clipboard.copy(newest.path)
                if !dir { print("copied \(tilde(newest.path))") }
            }
            if dir { print((newest.path as NSString).deletingLastPathComponent) }
            if finder || dir || copy { return }
            for save in matches.prefix(limit) {
                print("\(History.ago(save.ts).padding(toLength: 8, withPad: " ", startingAt: 0))  \(tilde(save.path))")
            }
        }
    }

    struct Dedupe: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Close Finder windows and tabs that show a folder already open in another.")

        @Flag(name: .shortAndLong, help: "Close every Finder window, not just duplicates.")
        var all: Bool = false

        func run() throws {
            do {
                let closed = all ? try Finder.closeAllWindows() : try Finder.closeDuplicateWindows()
                let kind = all ? "" : " duplicate"
                print(closed == 0 ? "no\(kind) Finder windows" : "closed \(closed)\(kind) Finder window\(closed == 1 ? "" : "s")")
            } catch let error as Finder.ScriptError {
                throw ValidationError(error.description)
            }
        }
    }
}

extension Winduz {
    struct Visit: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Record a visited directory (for chpwd hook).")

        @Argument(help: "Directory path visited. Defaults to current directory.")
        var path: String?

        func run() {
            let resolved = absolutePath(path ?? FileManager.default.currentDirectoryPath)
            VisitLog.shared.append(path: resolved)
        }
    }

    struct Top: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Show top visited directories by frecency.")

        @Option(name: .shortAndLong, help: "Max entries to show.")
        var limit: Int = 20

        @Flag(name: .long, help: "Roll visits up to their directory tree (git checkout).")
        var tree: Bool = false

        func run() {
            if tree {
                let trees = History.trees().prefix(limit)
                if trees.isEmpty { print("(no visits recorded)"); return }
                for t in trees {
                    let line = String(format: "%6.2f  %8@  %4d visits  ", t.score, History.ago(t.last), t.visits)
                    print(line + tilde(t.root))
                }
                return
            }
            let top = VisitLog.shared.topPaths(limit: limit)
            if top.isEmpty { print("(no visits recorded)"); return }
            for (path, score) in top {
                print(String(format: "%6.2f  %@", score, path))
            }
        }
    }

    struct Find: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Search every visited or noted directory by name, path or note.",
            discussion: "Example: wz find tax 2025"
        )

        @Argument(help: "Words to match against the name, path or note; all must match.")
        var words: [String]

        @Flag(name: .long, help: "Output as tab-separated name<TAB>path (for piping to fzf/awk).")
        var tab: Bool = false

        func run() {
            let hits = Ranker.search(words.joined(separator: " "), in: Ranker.allEntries())
            if hits.isEmpty {
                if !tab { print("(no match)") }
                return
            }
            let lastVisit = Dictionary(
                VisitLog.shared.loadAll().map { ($0.path, $0.ts) }, uniquingKeysWith: max
            )
            for hit in hits {
                if tab {
                    print("\(hit.name)\t\(hit.path)")
                } else {
                    let when = lastVisit[hit.path].map { History.ago($0) } ?? "never"
                    let note = hit.note.map { "  — \($0)" } ?? ""
                    print("\(when.padding(toLength: 8, withPad: " ", startingAt: 0))  \(tilde(hit.path))\(note)")
                }
            }
        }
    }

    struct Note: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Describe what a directory is about, so `wz find` and the window can find it by meaning.",
            discussion: """
                With no text, shows the directory's record, generating a description \
                from its contents if there is none yet. That is done locally; --ai \
                additionally asks Claude for a one-phrase summary and search keywords (--dry-run shows \
                what would be sent). The directory can lead: \
                `wz note ~/yew.io/hmrc tax records`. A first word is only taken as the \
                directory if it is written as a path (starts with /, ~ or .).
                """
        )

        @Argument(help: "Optional directory path, then the note. Quote it or just type the words.")
        var text: [String] = []

        @Option(name: .shortAndLong, help: "Favorite name or directory path. Defaults to current directory.")
        var dir: String?

        @Flag(name: .long, help: "Regenerate the description from the directory's contents. Your own note is kept.")
        var refresh: Bool = false

        @Flag(name: .long, help: "Also ask Claude for a one-phrase summary and search keywords. Sends the facts and top-level file names, never file contents.")
        var ai: Bool = false

        @Flag(name: .long, help: "With --ai: print what would be sent and stop.")
        var dryRun: Bool = false

        @Flag(name: .long, help: "Describe every visited project and favorite that has no description yet.")
        var all: Bool = false

        @Option(name: .shortAndLong, help: "With --all: how many directories, most used first. Defaults to all, or 20 with --ai.")
        var limit: Int?

        @Flag(name: .long, help: "Remove the note and the generated description.")
        var clear: Bool = false

        @Flag(name: .long, help: "List every described directory.")
        var list: Bool = false

        func run() throws {
            if list {
                let records = Notes.shared.load()
                if records.isEmpty { print("(no notes)"); return }
                for (path, record) in records.sorted(by: { $0.key < $1.key }) {
                    print("\(tilde(path))  — \(record.display ?? "")")
                }
                return
            }
            if all {
                try describeAll()
                return
            }
            var text = text
            var dir = dir
            if dir == nil, let first = text.first, ["/", "~", "."].contains(where: first.hasPrefix) {
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: absolutePath(first), isDirectory: &isDir), isDir.boolValue {
                    dir = first
                    text.removeFirst()
                }
            }
            let path = dir.flatMap { Store.shared.find(matching: $0)?.path }
                ?? absolutePath(dir ?? FileManager.default.currentDirectoryPath)
            if clear {
                try Notes.shared.remove(path)
                print("cleared \(tilde(path))")
                return
            }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
                throw ValidationError("not a directory: \(path)")
            }
            if !text.isEmpty {
                try Notes.shared.setNote(text.joined(separator: " "), for: path)
            }
            if dryRun {
                print(Summarizer.prompt(for: path, facts: Describer.describe(path).facts))
                return
            }
            try describe(path, force: refresh)
            show(path)
        }

        /// Fill in whatever is missing for `path`; `force` redoes it all.
        private func describe(_ path: String, force: Bool) throws {
            if force || Notes.shared.record(for: path)?.facts == nil {
                let (facts, summary) = Describer.describe(path)
                try Notes.shared.setGenerated(facts: facts, summary: summary, for: path)
            }
            // Summaries from before keywords existed count as missing.
            if ai, force || Notes.shared.record(for: path)?.aiKeywords == nil,
               let facts = Notes.shared.record(for: path)?.facts {
                let result = try Summarizer.summarize(path, facts: facts)
                try Notes.shared.setAISummary(result.summary, keywords: result.keywords, for: path)
            }
        }

        private func describeAll() throws {
            // Tree roots and favorites, most used first; subdirectories of a
            // project are left alone so search isn't flooded with file counts.
            var paths = History.trees().map(\.root)
            for fav in Store.shared.loadRaw() where !paths.contains(fav.path) { paths.append(fav.path) }
            let records = Notes.shared.load()
            let todo = paths.filter { path in
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return false }
                if refresh { return true }
                return records[path]?.facts == nil || (ai && records[path]?.aiKeywords == nil)
            }.prefix(limit ?? (ai ? 20 : .max))

            if todo.isEmpty { print("nothing to describe"); return }
            if dryRun {
                for path in todo { print(tilde(path)) }
                return
            }
            for path in todo {
                do {
                    try describe(path, force: refresh)
                    print("\(tilde(path))  — \(Notes.shared.record(for: path)?.display ?? "")")
                } catch let failure as Summarizer.Failure {
                    // One bad answer shouldn't stop the run, but a missing CLI will fail every time.
                    if case .notInstalled = failure { throw failure }
                    eprint("\(tilde(path)): \(failure)")
                }
            }
        }

        private func show(_ path: String) {
            guard let record = Notes.shared.record(for: path) else { return }
            var rows: [(String, String)] = []
            if let note = record.note { rows.append(("note", note)) }
            if let ai = record.aiSummary { rows.append(("ai", ai)) }
            if let words = record.aiKeywords, !words.isEmpty { rows.append(("keywords", words.joined(separator: ", "))) }
            if let summary = record.summary { rows.append(("summary", summary)) }
            if let facts = record.facts {
                rows.append(("kind", facts.kind))
                if let n = facts.projects { rows.append(("projects", String(n))) }
                if !facts.languages.isEmpty { rows.append(("languages", facts.languages.joined(separator: ", "))) }
                if let remote = facts.remote { rows.append(("remote", remote)) }
                if !facts.fileTypes.isEmpty {
                    let types = facts.fileTypes.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
                    rows.append(("files", types.map { "\($0.value) \($0.key)" }.joined(separator: ", ")))
                }
                if !facts.subdirs.isEmpty { rows.append(("subdirs", facts.subdirs.joined(separator: ", "))) }
            }
            if let t = History.stats(for: path) {
                rows.append(("visits", "\(t.visits), last \(History.ago(t.last))"))
            }
            print(tilde(path))
            for (label, value) in rows {
                print("  \(label.padding(toLength: 10, withPad: " ", startingAt: 0)) \(value)")
            }
        }
    }

    struct Info: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Show visit history for a directory's tree (defaults to current directory).")

        @Argument(help: "Favorite name or directory path. Defaults to current directory.")
        var query: String?

        func run() throws {
            let path = query.flatMap { Store.shared.find(matching: $0)?.path }
                ?? absolutePath(query ?? FileManager.default.currentDirectoryPath)
            let root = History.treeRoot(of: path)
            print(tilde(root))
            if let about = (Notes.shared.record(for: path) ?? Notes.shared.record(for: root))?.display {
                print("  about        \(about)")
            }
            guard let t = History.stats(for: path) else {
                print("  (no visits recorded)")
                return
            }
            let day = DateFormatter()
            day.dateFormat = "yyyy-MM-dd HH:mm"
            print("  last visit   \(History.ago(t.last)) (\(day.string(from: t.last)))")
            print("  first seen   \(day.string(from: t.first))")
            print("  visits       \(t.visits) on \(t.activeDays) day\(t.activeDays == 1 ? "" : "s")")
            print(String(format: "  frecency     %.2f", t.score))
            if t.subdirs.count > 1 {
                print("  most visited")
                for (sub, count) in t.subdirs.sorted(by: { ($0.value, $1.key) > ($1.value, $0.key) }).prefix(8) {
                    let rel = sub == t.root ? "." : String(sub.dropFirst(t.root.count + 1))
                    print(String(format: "    %4d  %@", count, rel))
                }
            }
        }
    }

    struct Cheat: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Show every command, shell function and keyboard shortcut.")

        func run() {
            print(Help.render())
        }
    }
}

// MARK: - Entry point
//
// ArgumentParser's stock errors are terse, and with a default subcommand an
// unknown command is reported as a bad argument to `ls`. Handle both here.

func eprint(_ text: String) {
    FileHandle.standardError.write(Data((text + "\n").utf8))
}

func editDistance(_ a: String, _ b: String) -> Int {
    let a = Array(a), b = Array(b)
    var row = Array(0...b.count)
    for i in 1...max(a.count, 1) where !a.isEmpty {
        var prev = row[0]
        row[0] = i
        for j in 1...max(b.count, 1) where !b.isEmpty {
            let cur = row[j]
            row[j] = min(row[j] + 1, row[j - 1] + 1, prev + (a[i - 1] == b[j - 1] ? 0 : 1))
            prev = cur
        }
    }
    return row[b.count]
}

let commands = Winduz.configuration.subcommands.map { (name: $0._commandName, type: $0) }
let arguments = Array(CommandLine.arguments.dropFirst())
let named = arguments.first.flatMap { first in commands.first { $0.name == first } }

if let first = arguments.first, !first.hasPrefix("-"), first != "help", named == nil {
    eprint("wz: no command '\(first)'")
    // One typo away, or the same letters shuffled ("noet").
    let close = commands.map(\.name).filter {
        $0.hasPrefix(first) || editDistance($0, first) <= 1 || $0.sorted() == first.sorted()
    }
    if !close.isEmpty {
        eprint("Did you mean: \(close.map { "wz \($0)" }.joined(separator: ", "))?")
    }
    var isDir: ObjCBool = false
    if FileManager.default.fileExists(atPath: absolutePath(first), isDirectory: &isDir), isDir.boolValue {
        eprint("To open that directory: wz open \(first)")
    }
    eprint("\nCommands:")
    let width = commands.map(\.name.count).max() ?? 0
    for command in commands {
        let name = command.name.padding(toLength: width, withPad: " ", startingAt: 0)
        eprint("  \(name)  \(command.type.configuration.abstract)")
    }
    eprint("\n`wz cheat` shows usage for each, plus shell functions and shortcuts.")
    exit(64)
}

do {
    var command = try Winduz.parseAsRoot(arguments)
    do {
        try command.run()
    } catch {
        // The arguments parsed fine, so usage text would only be noise here.
        eprint("\(named.map { "wz \($0.name)" } ?? "wz"): \(Winduz.message(for: error))")
        exit(1)
    }
} catch {
    // --help and friends arrive as "errors" with a success exit code.
    if Winduz.exitCode(for: error) == .success { Winduz.exit(withError: error) }
    let prefix = named.map { "wz \($0.name)" } ?? "wz"
    eprint("\(prefix): \(Winduz.message(for: error))\n")
    eprint(Winduz.helpMessage(for: named?.type ?? Winduz.self))
    exit(Winduz.exitCode(for: error).rawValue)
}
