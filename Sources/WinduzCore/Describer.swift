import Foundation

/// Derives `DirFacts` and a one-line summary from what is on disk. Everything
/// here is local and deterministic: it reads file names, the README's opening
/// lines and the git config, and nothing else.
public enum Describer {
    static let manifests: [(file: String, language: String)] = [
        ("Package.swift", "Swift"), ("Cargo.toml", "Rust"), ("go.mod", "Go"),
        ("pyproject.toml", "Python"), ("setup.py", "Python"), ("requirements.txt", "Python"),
        ("tsconfig.json", "TypeScript"), ("package.json", "JavaScript"), ("Gemfile", "Ruby"),
        ("pom.xml", "Java"), ("build.gradle", "Java"), ("build.gradle.kts", "Kotlin"),
        ("CMakeLists.txt", "C++"), ("platformio.ini", "Arduino"), ("mix.exs", "Elixir"),
    ]

    static let codeExts: [String: String] = [
        "swift": "Swift", "py": "Python", "ts": "TypeScript", "tsx": "TypeScript",
        "js": "JavaScript", "jsx": "JavaScript", "rs": "Rust", "go": "Go", "rb": "Ruby",
        "java": "Java", "kt": "Kotlin", "c": "C", "h": "C", "cpp": "C++", "cc": "C++",
        "cs": "C#", "php": "PHP", "sh": "Shell", "sql": "SQL", "tf": "Terraform",
        "ino": "Arduino", "ex": "Elixir", "lua": "Lua",
    ]

    static let docExts: Set<String> = [
        "pdf", "doc", "docx", "xls", "xlsx", "csv", "ppt", "pptx", "txt", "md", "rtf",
        "pages", "numbers", "key", "jpg", "jpeg", "png", "heic", "eml", "odt", "ods",
    ]

    static let skipDirs: Set<String> = [
        "node_modules", "build", "dist", "target", "venv", "Pods", "DerivedData", "__pycache__", "vendor",
    ]

    static let maxDepth = 3
    static let maxFiles = 5000

    public static func describe(_ path: String) -> (facts: DirFacts, summary: String) {
        let (dirs, files) = children(of: path)
        let name = (path as NSString).lastPathComponent
        let isProject = looksLikeProject(path, files: files)

        // A directory of projects is described as such, not project by project.
        // Several separate git checkouts settle it, even if a stray manifest
        // sits at the top; a monorepo has one checkout at its root instead.
        if !hasGit(path) {
            let subpaths = dirs.map { (path as NSString).appendingPathComponent($0) }
            let checkouts = subpaths.filter(hasGit).count
            let projects = subpaths.filter { looksLikeProject($0, files: children(of: $0).files) }.count
            if checkouts >= 3 || (!isProject && projects >= 3 && projects * 2 >= dirs.count) {
                let facts = DirFacts(kind: "collection", projects: projects)
                return (facts, "Collection of \(projects) projects")
            }
        }

        var counts: [String: Int] = [:]
        var budget = maxFiles
        countExtensions(in: path, depth: 1, into: &counts, budget: &budget)

        var languages: [String] = []
        for manifest in manifests where files.contains(manifest.file) && !languages.contains(manifest.language) {
            languages.append(manifest.language)
        }
        var byLanguage: [String: Int] = [:]
        for (ext, n) in counts {
            if let language = codeExts[ext] { byLanguage[language, default: 0] += n }
        }
        for (language, n) in byLanguage.sorted(by: { ($0.value, $1.key) > ($1.value, $0.key) })
        where n >= 2 && languages.count < 3 && !languages.contains(language) {
            languages.append(language)
        }

        let codeCount = byLanguage.values.reduce(0, +)
        let docCount = counts.filter { docExts.contains($0.key) }.values.reduce(0, +)
        let kind = isProject ? "project" : docCount > codeCount ? "documents" : codeCount > 0 ? "code" : "directory"

        let top = counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(6)
        var facts = DirFacts(kind: kind)
        facts.languages = languages
        facts.remote = gitRemote(path)
        facts.readme = readmeLine(path, files: files, name: name)
        facts.fileTypes = Dictionary(uniqueKeysWithValues: top.map { ($0.key, $0.value) })
        facts.subdirs = Array(dirs.filter { !skipDirs.contains($0) }.prefix(12))

        return (facts, summarize(facts, top: top.map { ($0.key, $0.value) }))
    }

    static func summarize(_ facts: DirFacts, top: [(String, Int)]) -> String {
        let languages = facts.languages.joined(separator: ", ")
        if facts.kind == "project" {
            if let readme = facts.readme {
                return languages.isEmpty ? readme : "\(readme) (\(languages))"
            }
            return languages.isEmpty ? "Project" : "\(languages) project"
        }
        var parts: [String] = []
        if !top.isEmpty {
            parts.append(top.prefix(4).map { "\($0.1) \($0.0)" }.joined(separator: ", "))
        }
        if !facts.subdirs.isEmpty {
            let shown = facts.subdirs.prefix(5).joined(separator: ", ")
            parts.append("subdirs \(shown)\(facts.subdirs.count > 5 ? ", …" : "")")
        }
        if let readme = facts.readme { parts.insert(readme, at: 0) }
        return parts.isEmpty ? "Empty directory" : parts.joined(separator: "; ")
    }

    // MARK: - Reading the directory

    /// Non-hidden entries, sorted, split into directories and files.
    static func children(of path: String) -> (dirs: [String], files: [String]) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        var dirs: [String] = [], files: [String] = []
        for name in names.sorted() where !name.hasPrefix(".") {
            var isDir: ObjCBool = false
            let full = (path as NSString).appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: full, isDirectory: &isDir) else { continue }
            if isDir.boolValue { dirs.append(name) } else { files.append(name) }
        }
        return (dirs, files)
    }

    static func hasGit(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: (path as NSString).appendingPathComponent(".git"))
    }

    static func looksLikeProject(_ path: String, files: [String]) -> Bool {
        hasGit(path) || manifests.contains { files.contains($0.file) }
    }

    static func countExtensions(in path: String, depth: Int, into counts: inout [String: Int], budget: inout Int) {
        let (dirs, files) = children(of: path)
        for file in files {
            guard budget > 0 else { return }
            budget -= 1
            let ext = (file as NSString).pathExtension.lowercased()
            if !ext.isEmpty { counts[ext, default: 0] += 1 }
        }
        guard depth < maxDepth else { return }
        for dir in dirs where !skipDirs.contains(dir) {
            countExtensions(in: (path as NSString).appendingPathComponent(dir), depth: depth + 1, into: &counts, budget: &budget)
        }
    }

    /// First line of prose in the README; falls back to its heading unless
    /// that just repeats the directory name.
    static func readmeLine(_ path: String, files: [String], name: String) -> String? {
        guard let file = files.first(where: { $0.lowercased().hasPrefix("readme") }),
              let handle = FileHandle(forReadingAtPath: (path as NSString).appendingPathComponent(file)) else { return nil }
        defer { try? handle.close() }
        let head = String(decoding: handle.readData(ofLength: 4096), as: UTF8.self)

        var heading: String?
        for raw in head.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("<") || line.hasPrefix("[!") || line.hasPrefix("![")
                || line.hasPrefix("```") || Set(line).isSubset(of: ["=", "-"]) { continue }
            if line.hasPrefix("#") {
                if heading == nil { heading = String(line.drop(while: { $0 == "#" || $0 == " " })) }
                continue
            }
            return clip(line)
        }
        if let heading, heading.lowercased() != name.lowercased() { return clip(heading) }
        return nil
    }

    /// "git@github.com:paul-wolf/winduz.git" -> "github.com/paul-wolf/winduz".
    static func gitRemote(_ path: String) -> String? {
        let config = (path as NSString).appendingPathComponent(".git/config")
        guard let content = try? String(contentsOfFile: config, encoding: .utf8) else { return nil }
        var inOrigin = false
        for raw in content.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { inOrigin = line == "[remote \"origin\"]"; continue }
            guard inOrigin, line.hasPrefix("url"), let eq = line.firstIndex(of: "=") else { continue }
            var url = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            for prefix in ["https://", "http://", "ssh://", "git://"] where url.hasPrefix(prefix) {
                url = String(url.dropFirst(prefix.count))
            }
            if let at = url.firstIndex(of: "@") { url = String(url[url.index(after: at)...]) }
            if url.hasSuffix(".git") { url = String(url.dropLast(4)) }
            return url.replacingOccurrences(of: ":", with: "/")
        }
        return nil
    }

    private static func clip(_ text: String, to limit: Int = 140) -> String {
        text.count <= limit ? text : String(text.prefix(limit - 1)) + "…"
    }
}
