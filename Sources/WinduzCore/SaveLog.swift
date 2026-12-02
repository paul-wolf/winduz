import Foundation

public struct SavedFile: Codable, Equatable {
    public let path: String
    public let ts: Date
}

/// Files recently written somewhere a person would save them, as seen by
/// `SaveWatcher`. Kept as an append-only `saves.jsonl`, trimmed now and then.
public final class SaveLog {
    public static let shared = SaveLog()

    public let fileURL: URL
    private let maxLines = 2000
    private let keepLines = 500

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            let dir = appSupport.appendingPathComponent("Winduz", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.fileURL = dir.appendingPathComponent("saves.jsonl")
        }
    }

    public func append(path: String, at ts: Date = Date()) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard var line = try? encoder.encode(SavedFile(path: path, ts: ts)) else { return }
        line.append(0x0A)
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            if let end = try? handle.seekToEnd(), end > UInt64(maxLines * 150) {
                try? handle.close()
                trim()
                append(path: path, at: ts)
                return
            }
            try? handle.write(contentsOf: line)
        } else {
            try? line.write(to: fileURL, options: .atomic)
        }
    }

    public func loadAll() -> [SavedFile] {
        guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return content.split(separator: "\n").compactMap { line in
            line.data(using: .utf8).flatMap { try? decoder.decode(SavedFile.self, from: $0) }
        }
    }

    /// Newest first, one entry per path, only files that still exist. The
    /// filter's name rules are applied again, so tightening them also hides
    /// entries logged before.
    public func recent(limit: Int = 20) -> [SavedFile] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path + "/"
        var seen = Set<String>()
        var out: [SavedFile] = []
        for save in loadAll().reversed() where !seen.contains(save.path) {
            seen.insert(save.path)
            if save.path.hasPrefix(home), !SaveFilter.passesNameRules(String(save.path.dropFirst(home.count))) { continue }
            guard FileManager.default.fileExists(atPath: save.path) else { continue }
            out.append(save)
            if out.count == limit { break }
        }
        return out
    }

    private func trim() {
        guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { return }
        let kept = content.split(separator: "\n").suffix(keepLines).joined(separator: "\n") + "\n"
        try? kept.write(to: fileURL, atomically: true, encoding: .utf8)
    }
}

/// Decides whether a changed path is a file someone saved, rather than an app
/// or tool churning its own state. String rules first; the git and package
/// checks touch the disk, so they are cached per directory.
public final class SaveFilter {
    let home: String
    private var gitCache: [String: Bool] = [:]
    private var packageCache: [String: Bool] = [:]
    private var cacheBorn = Date()

    public init(home: String = FileManager.default.homeDirectoryForCurrentUser.path) {
        self.home = home
    }

    /// Under ~/Library only these hold user documents.
    static let libraryAllowed = [
        "Library/Mobile Documents/",  // iCloud Drive
        "Library/CloudStorage/",      // Dropbox, Google Drive, OneDrive…
    ]

    static let noiseDirs: Set<String> = [
        "node_modules", "DerivedData", "__pycache__", "venv", "Pods", "Caches", "tmp",
    ]
    static let noiseSuffixes = [
        ".tmp", ".temp", ".swp", ".swx", ".crdownload", ".download", ".part", ".partial", ".lock", "~",
        // App state, not documents.
        ".plist", ".sqlite", ".sqlite-wal", ".sqlite-shm", ".db", ".db-wal", ".db-shm", "-journal",
    ]
    static let noiseFragments = ["Document Being Saved By", ".sb-", "~$"]

    /// The path to record for a change at `path` (a document package's root
    /// when the change is inside one), or nil if it is noise.
    public func savedPath(for path: String) -> String? {
        guard path.hasPrefix(home + "/") else { return nil }
        let rel = String(path.dropFirst(home.count + 1))
        guard Self.passesNameRules(rel) else { return nil }

        if Date().timeIntervalSince(cacheBorn) > 600 {
            gitCache.removeAll()
            packageCache.removeAll()
            cacheBorn = Date()
        }

        // A document package (.pages, .key, .rtfd…) changes from the inside;
        // report the package. Libraries and apps are not saves.
        var target = path
        let parts = rel.split(separator: "/").map(String.init)
        var dir = home
        for part in parts.dropLast() {
            dir += "/" + part
            if isPackage(dir) {
                target = dir
                break
            }
        }
        let ext = (target as NSString).pathExtension.lowercased()
        if ext == "app" || ext.hasSuffix("library") { return nil }

        if insideGitCheckout((target as NSString).deletingLastPathComponent) { return nil }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target, isDirectory: &isDir) else { return nil }
        if isDir.boolValue && target == path { return nil }
        return target
    }

    /// Pure string rules on a home-relative path.
    static func passesNameRules(_ rel: String) -> Bool {
        if rel.hasPrefix("Library/") {
            // Not app containers: apps keep their own state in Data/Documents.
            if !libraryAllowed.contains(where: { rel.hasPrefix($0) }) { return false }
        }
        let parts = rel.split(separator: "/")
        guard let name = parts.last else { return false }
        for part in parts {
            if part.hasPrefix(".") || noiseDirs.contains(String(part)) { return false }
        }
        if noiseSuffixes.contains(where: { name.hasSuffix($0) }) { return false }
        if noiseFragments.contains(where: { rel.contains($0) }) { return false }
        return true
    }

    /// Whether `dir` is in a git checkout. Home itself is not a root, so a
    /// dotfiles repo in ~ does not hide everything.
    func insideGitCheckout(_ dir: String) -> Bool {
        if dir == home || !dir.hasPrefix(home + "/") { return false }
        if let hit = gitCache[dir] { return hit }
        let result = FileManager.default.fileExists(atPath: dir + "/.git")
            || insideGitCheckout((dir as NSString).deletingLastPathComponent)
        gitCache[dir] = result
        return result
    }

    private func isPackage(_ dir: String) -> Bool {
        if let hit = packageCache[dir] { return hit }
        let values = try? URL(fileURLWithPath: dir).resourceValues(forKeys: [.isPackageKey])
        let result = values?.isPackage ?? false
        packageCache[dir] = result
        return result
    }
}
