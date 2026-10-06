import Foundation

/// Interaction history for one directory tree, aggregated from the visit log.
/// Pure data: says nothing about what the tree contains or how it is displayed.
public struct TreeStats {
    public let root: String
    public var visits: Int
    public var first: Date
    public var last: Date
    public var activeDays: Int
    public var score: Double
    /// Visit counts per directory inside the tree, keyed by absolute path.
    public var subdirs: [String: Int]
}

public enum History {
    /// The tree a directory belongs to: the nearest enclosing git checkout,
    /// else the directory itself. The home directory never acts as a root for
    /// its children, so a dotfiles repo in ~ does not swallow everything.
    public static func treeRoot(of path: String) -> String {
        var cache: [String: String] = [:]
        return treeRoot(of: path, cache: &cache)
    }

    static func treeRoot(of path: String, cache: inout [String: String]) -> String {
        if let hit = cache[path] { return hit }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var root = path
        var dir = path
        while dir != "/" && !dir.isEmpty && (dir != home || path == home) {
            if FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent(".git")) {
                root = dir
                break
            }
            dir = (dir as NSString).deletingLastPathComponent
        }
        cache[path] = root
        return root
    }

    /// Every visited tree, ranked by frecency (same decay as `VisitLog.topPaths`).
    public static func trees(
        visits: [Visit] = VisitLog.shared.loadAll(),
        halflifeDays: Double = 14,
        now: Date = Date()
    ) -> [TreeStats] {
        var cache: [String: String] = [:]
        var stats: [String: TreeStats] = [:]
        var days: [String: Set<Int>] = [:]
        let calendar = Calendar.current

        for v in visits {
            let root = treeRoot(of: v.path, cache: &cache)
            let ageDays = now.timeIntervalSince(v.ts) / 86400.0
            var s = stats[root] ?? TreeStats(
                root: root, visits: 0, first: v.ts, last: v.ts, activeDays: 0, score: 0, subdirs: [:]
            )
            s.visits += 1
            s.first = min(s.first, v.ts)
            s.last = max(s.last, v.ts)
            s.score += exp(-ageDays / halflifeDays)
            s.subdirs[v.path, default: 0] += 1
            stats[root] = s
            days[root, default: []].insert(calendar.ordinality(of: .day, in: .era, for: v.ts) ?? 0)
        }

        return stats.values
            .map { s in
                var s = s
                s.activeDays = days[s.root]?.count ?? 0
                return s
            }
            .sorted { $0.score > $1.score }
    }

    public static func stats(for path: String) -> TreeStats? {
        let root = treeRoot(of: path)
        return trees().first { $0.root == root }
    }

    /// "just now", "5h ago", "3d ago", "6w ago".
    public static func ago(_ date: Date, now: Date = Date()) -> String {
        let s = max(0, now.timeIntervalSince(date))
        switch s {
        case ..<60: return "just now"
        case ..<3600: return "\(Int(s / 60))m ago"
        case ..<86400: return "\(Int(s / 3600))h ago"
        case ..<(86400 * 14): return "\(Int(s / 86400))d ago"
        default: return "\(Int(s / (86400 * 7)))w ago"
        }
    }
}
