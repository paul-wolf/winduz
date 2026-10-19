import Foundation

/// Facts read off a directory's contents. No visit data: that lives in the
/// visit log and is joined in at display time.
public struct DirFacts: Codable, Equatable {
    /// "project", "collection", "documents", "code" or "directory".
    public var kind: String
    public var languages: [String] = []
    public var remote: String?
    /// First line of prose in the README, else its heading.
    public var readme: String?
    /// Most common file extensions with counts.
    public var fileTypes: [String: Int] = [:]
    public var subdirs: [String] = []
    /// For a collection: how many projects it holds.
    public var projects: Int?
}

/// What a directory is about. `note` is the user's own words and is never
/// overwritten; `summary` and `facts` are generated and can be refreshed.
public struct DirRecord: Codable, Equatable {
    public var note: String?
    public var summary: String?
    /// One-phrase description written by Claude, only when asked for with `--ai`.
    public var aiSummary: String?
    /// Words to find it by that the summary doesn't contain ("tax" for an hmrc folder), also from `--ai`.
    public var aiKeywords: [String]?
    public var facts: DirFacts?
    public var generatedAt: Date?

    public init(note: String? = nil) {
        self.note = note
    }

    /// The one line to show for this directory.
    public var display: String? { note ?? aiSummary ?? summary }

    /// Everything search should match on.
    public var searchText: String {
        var parts = [note, aiSummary, summary, facts?.kind, facts?.remote, facts?.readme].compactMap { $0 }
        parts += facts?.languages ?? []
        parts += facts?.fileTypes.keys.sorted() ?? []
        parts += facts?.subdirs ?? []
        parts += aiKeywords ?? []
        return parts.joined(separator: " ")
    }

    var isEmpty: Bool { note == nil && summary == nil && aiSummary == nil && facts == nil }
}

/// Content layer, kept apart from the visit history and keyed by directory path.
public final class Notes {
    public static let shared = Notes()

    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            let dir = appSupport.appendingPathComponent("Winduz", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.fileURL = dir.appendingPathComponent("notes.json")
        }
    }

    /// Records keyed by absolute directory path.
    public func load() -> [String: DirRecord] {
        guard let data = try? Data(contentsOf: fileURL) else { return [:] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let records = try? decoder.decode([String: DirRecord].self, from: data) { return records }
        // First format: path -> note text.
        let plain = (try? decoder.decode([String: String].self, from: data)) ?? [:]
        return plain.mapValues { DirRecord(note: $0) }
    }

    public func record(for path: String) -> DirRecord? {
        load()[path]
    }

    /// Set the user's note for `path`; nil or blank text removes just the note.
    public func setNote(_ text: String?, for path: String) throws {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        try update(path) { $0.note = trimmed.isEmpty ? nil : trimmed }
    }

    public func setGenerated(facts: DirFacts, summary: String, for path: String) throws {
        try update(path) {
            $0.facts = facts
            $0.summary = summary
            $0.generatedAt = Date()
        }
    }

    public func setAISummary(_ text: String, keywords: [String], for path: String) throws {
        try update(path) {
            $0.aiSummary = text
            $0.aiKeywords = keywords
        }
    }

    public func remove(_ path: String) throws {
        var records = load()
        records[path] = nil
        try save(records)
    }

    private func update(_ path: String, _ change: (inout DirRecord) -> Void) throws {
        var records = load()
        var record = records[path] ?? DirRecord()
        change(&record)
        records[path] = record.isEmpty ? nil : record
        try save(records)
    }

    private func save(_ records: [String: DirRecord]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(records).write(to: fileURL, options: .atomic)
    }
}
