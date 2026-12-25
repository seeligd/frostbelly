import Foundation

/// A finished run on this device. The racer is unknown for best times set before runs were listed.
struct BestRun: Equatable {
    var time: Float, racer: Int? = nil
    var hundredths: Int { Int((time * 100).rounded()) }
}

/// The fastest runs of a course, with the run just finished among them.
struct Leaderboard: Equatable {
    struct Row: Equatable, Identifiable { let rank: Int, run: BestRun, isThis: Bool; var id: Int { rank } }
    private static let shown = 5, kept = 20
    private(set) var rows: [Row] = []

    /// Always includes the new run: when it is not among the fastest it takes the last row, with its real rank.
    init(_ earlier: [BestRun], adding run: BestRun) {
        let sorted = earlier.sorted { $0.time < $1.time }, at = sorted.firstIndex { run.time < $0.time } ?? sorted.count
        var all = sorted.enumerated().map { Row(rank: $0 < at ? $0 + 1 : $0 + 2, run: $1, isThis: false) }
        all.insert(Row(rank: at + 1, run: run, isThis: true), at: at)
        rows = at < Self.shown ? Array(all.prefix(Self.shown)) : Array(all.prefix(Self.shown - 1)) + [all[at]]
    }

    private static func key(_ course: String) -> String { "runs.\(course)" }

    static func load(_ course: String) -> [BestRun] {
        (UserDefaults.standard.stringArray(forKey: key(course)) ?? []).compactMap {
            let p = $0.split(separator: " "); guard let t = p.first.flatMap({ Float($0) }), t.isFinite, t > 0 else { return nil }
            return BestRun(time: t, racer: p.count > 1 ? Int(p[1]) : nil)
        }
    }
    static func save(_ runs: [BestRun], course: String) {
        let text = runs.sorted { $0.time < $1.time }.prefix(kept).map { r in r.racer.map { "\(r.time) \($0)" } ?? "\(r.time)" }
        UserDefaults.standard.set(Array(text), forKey: key(course))
    }
}
