import Foundation

/// Opt-in: asks Claude (through the `claude` CLI) for a one-phrase description
/// of a directory. It is sent the directory's facts and the names of its
/// top-level entries — never file contents.
public enum Summarizer {
    public enum Failure: Error, CustomStringConvertible {
        case notInstalled
        case failed(String)

        public var description: String {
            switch self {
            case .notInstalled: return "the `claude` command was not found on PATH"
            case .failed(let detail): return "claude did not return a summary: \(detail)"
            }
        }
    }

    static let instructions = """
        You label directories on someone's computer so they can find them later by meaning. \
        Reply with one short phrase, at most 12 words, saying what the directory is for. \
        Prefer its real-world purpose (tax records, client invoices, drone firmware) over a list \
        of file types. Use only the facts given; do not guess beyond them. \
        Reply with the phrase alone: no quotes, no preamble, no trailing full stop.
        """

    /// Exactly what is sent, so it can be shown before anything leaves the machine.
    public static func prompt(for path: String, facts: DirFacts) -> String {
        let (dirs, files) = Describer.children(of: path)
        var lines = ["Path: \((path as NSString).abbreviatingWithTildeInPath)", "Kind: \(facts.kind)"]
        if let n = facts.projects { lines.append("Projects inside: \(n)") }
        if !facts.languages.isEmpty { lines.append("Languages: \(facts.languages.joined(separator: ", "))") }
        if let remote = facts.remote { lines.append("Git remote: \(remote)") }
        if let readme = facts.readme { lines.append("README opens: \(readme)") }
        if !facts.fileTypes.isEmpty {
            let types = facts.fileTypes.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
            lines.append("File types: \(types.map { "\($0.value) \($0.key)" }.joined(separator: ", "))")
        }
        if !dirs.isEmpty { lines.append("Subdirectories: \(dirs.prefix(40).joined(separator: ", "))") }
        if !files.isEmpty { lines.append("Files: \(files.prefix(40).joined(separator: ", "))") }
        return lines.joined(separator: "\n")
    }

    public static func summarize(_ path: String, facts: DirFacts, timeout: TimeInterval = 90) throws -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        // No tools and a neutral working directory: the model sees the prompt and nothing else.
        task.arguments = [
            "claude", "-p", "--model", "haiku", "--tools", "",
            "--no-session-persistence", "--strict-mcp-config",
            "--system-prompt", instructions,
        ]
        task.currentDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory())
        let input = Pipe(), output = Pipe(), errors = Pipe()
        task.standardInput = input
        task.standardOutput = output
        task.standardError = errors
        do {
            try task.run()
        } catch {
            throw Failure.notInstalled
        }
        input.fileHandleForWriting.write(Data(prompt(for: path, facts: facts).utf8))
        try? input.fileHandleForWriting.close()

        let deadline = DispatchTime.now() + timeout
        DispatchQueue.global().asyncAfter(deadline: deadline) { if task.isRunning { task.terminate() } }
        let out = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let err = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        task.waitUntilExit()

        if task.terminationStatus == 127 { throw Failure.notInstalled }
        let phrase = out.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: "\n").first?
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'. ")) ?? ""
        guard task.terminationStatus == 0, !phrase.isEmpty else {
            let detail = (err.isEmpty ? out : err).trimmingCharacters(in: .whitespacesAndNewlines)
            throw Failure.failed(detail.isEmpty ? "exit \(task.terminationStatus)" : String(detail.prefix(300)))
        }
        return String(phrase.prefix(160))
    }
}
