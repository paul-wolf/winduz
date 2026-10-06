import Foundation

public struct ScoredEntry {
    public let name: String
    public let path: String
    public let score: Double
    public let isFavorite: Bool
    /// The user's note, else the generated summary.
    public var note: String? = nil
    /// Note, summary and facts, for search.
    public var searchText: String = ""
}

public enum Ranker {
    /// Favorites get this bonus added to their visit score — roughly equivalent
    /// to visiting once a day for a week, so pinned dirs stay visible even when
    /// you haven't cd'd there recently.
    public static let favoriteBoost: Double = 7.0

    /// Every favorite and every directory ever visited, best first.
    public static func allEntries() -> [ScoredEntry] {
        let favorites = Store.shared.loadRaw()
        let favPaths = Set(favorites.map { $0.path })
        let visited = VisitLog.shared.topPaths(limit: .max)
        let visitScores = Dictionary(uniqueKeysWithValues: visited)

        let notes = Notes.shared.load()
        var seen = favPaths

        var entries: [ScoredEntry] = []

        // All favorites, with boost
        for fav in favorites {
            let score = (visitScores[fav.path] ?? 0) + favoriteBoost
            entries.append(ScoredEntry(name: fav.name, path: fav.path, score: score, isFavorite: true, note: notes[fav.path]?.display, searchText: notes[fav.path]?.searchText ?? ""))
        }

        // Visited dirs that are not favorites
        for (path, score) in visited {
            guard !favPaths.contains(path) else { continue }
            let name = (path as NSString).lastPathComponent
            entries.append(ScoredEntry(name: name, path: path, score: score, isFavorite: false, note: notes[path]?.display, searchText: notes[path]?.searchText ?? ""))
            seen.insert(path)
        }

        // Noted dirs are findable even if never visited
        for (path, record) in notes where !seen.contains(path) {
            let name = (path as NSString).lastPathComponent
            entries.append(ScoredEntry(name: name, path: path, score: 0, isFavorite: false, note: record.display, searchText: record.searchText))
        }

        return entries.sorted { $0.score > $1.score }
    }

    /// The short list shown when nothing is typed: visits to a project's
    /// subdirectories count toward the project, so one busy repo takes one
    /// slot instead of five. Favorites always keep their own entry.
    public static func unifiedList(limit: Int = 30) -> [ScoredEntry] {
        let all = allEntries()
        let notes = Notes.shared.load()
        var cache: [String: String] = [:]
        var merged: [String: ScoredEntry] = [:]

        for entry in all where entry.isFavorite {
            merged[entry.path] = entry
        }
        for entry in all where !entry.isFavorite {
            let root = History.treeRoot(of: entry.path, cache: &cache)
            if let existing = merged[root] {
                merged[root] = ScoredEntry(
                    name: existing.name, path: root, score: existing.score + entry.score,
                    isFavorite: existing.isFavorite, note: existing.note, searchText: existing.searchText
                )
            } else {
                merged[root] = ScoredEntry(
                    name: (root as NSString).lastPathComponent, path: root, score: entry.score,
                    isFavorite: false, note: notes[root]?.display, searchText: notes[root]?.searchText ?? ""
                )
            }
        }

        return Array(merged.values.sorted { ($0.score, $1.path) > ($1.score, $0.path) }.prefix(limit))
    }

    /// Search the whole history, not just the short list, so a directory
    /// visited once months ago can still be found. Every word must match the
    /// name, path, note or generated description.
    public static func search(_ query: String, in entries: [ScoredEntry], limit: Int = 50) -> [ScoredEntry] {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { return entries }
        let hits = entries.filter { entry in
            let haystack = "\(entry.name) \(entry.path) \(entry.searchText)".lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
        return Array(hits.prefix(limit))
    }
}
