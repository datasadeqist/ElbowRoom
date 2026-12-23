// The thinking parts, free of UI so `make test` can check them: how fast the disk is filling,
// how serious that is, and what grew.
import Foundation

let GB: Int64 = 1_000_000_000
func fmt(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .decimal) }

struct Sample { let t: Double; let free: Double }   // seconds since 1970, bytes

enum Stage: Int, Comparable {
    case ok, soon, low, critical
    static func < (a: Stage, b: Stage) -> Bool { a.rawValue < b.rawValue }
}

struct Forecast {
    let bytesPerHour: Double, hoursLeft: Double
    let fast: Bool   // from the last 3 hours, not the last 2 days

    /// `samples` in time order, the last one being now.
    init?(_ samples: [Sample]) {
        guard let now = samples.last else { return nil }
        // A sudden gain means something was cleaned. The filling is measured from there on.
        let gb = Double(GB)
        let jump = samples.indices.dropFirst().last { samples[$0].free - samples[$0 - 1].free > 5 * gb } ?? 0
        let pts = samples[jump...]
        func rate(hours: Double, atLeast: Double) -> Double? {
            guard let f = pts.first(where: { now.t - $0.t <= hours * 3600 }), now.t - f.t >= atLeast * 3600 else { return nil }
            return (f.free - now.free) / (now.t - f.t) * 3600
        }
        let recent = rate(hours: 3, atLeast: 0.6).flatMap { $0 >= 2 * gb ? $0 : nil }
        let daily = rate(hours: 48, atLeast: 6).flatMap { $0 * 24 >= gb ? $0 : nil }
        // Whichever fills the disk sooner; a fast fill far from full is only a build, so days read better.
        if let r = recent, now.free / r < 48, r >= (daily ?? 0) { bytesPerHour = r; fast = true }
        else if let d = daily { bytesPerHour = d; fast = false }
        else { return nil }
        hoursLeft = max(0, now.free / bytesPerHour)
    }

    func text(now: Date = Date()) -> String {
        if fast {
            let when = hoursLeft < 18
                ? "around " + now.addingTimeInterval(hoursLeft * 3600).formatted(date: .omitted, time: .shortened)
                : "in about \(Int(hoursLeft)) hours"
            return "Losing \(fmt(Int64(bytesPerHour))) an hour, full \(when)"
        }
        let days = hoursLeft / 24
        return "Filling about \(fmt(Int64(bytesPerHour * 24))) a day"
            + (days < 30 ? ", full in about \(max(1, Int(days))) day\(Int(days) > 1 ? "s" : "")" : "")
    }
}

func stage(free: Int64, warn: Int64, hoursLeft: Double?) -> Stage {
    let h = hoursLeft ?? .infinity
    if free < warn / 3 || (h < 2 && free < 2 * warn) { return .critical }
    if free < warn { return .low }
    return h < 12 ? .soon : .ok
}

/// One check of the disk. `cleaned` holds the size each row had right before it was cleaned.
struct Snapshot: Codable {
    var t: Double, free: Int64, sizes: [String: Int64]
    var cleaned: [String: Int64]? = nil
}

struct History {
    var all: [Snapshot] = []

    mutating func add(_ s: Snapshot) {
        all.append(s)
        all = Array(all.filter { s.t - $0.t < 14 * 86400 }.suffix(500))
    }

    /// How much `key` grew since its smallest size in the last day. nil below 1 GB.
    func growth(_ key: String, now: Double) -> (bytes: Int64, hours: Double)? {
        let pts = all.filter { now - $0.t <= 26 * 3600 }.compactMap { s in s.sizes[key].map { (s.t, $0) } }
        guard let last = pts.last, let low = pts.reversed().min(by: { $0.1 < $1.1 }), last.1 - low.1 >= GB else { return nil }
        return (last.1 - low.1, (now - low.0) / 3600)
    }

    static func text(_ g: (bytes: Int64, hours: Double)) -> String {
        "+\(fmt(g.bytes)) in " + (g.hours < 1.5 ? "the last hour" : g.hours < 20 ? "\(Int(g.hours.rounded())) hours" : "a day")
    }

    /// True when most of what the last clean removed was back within a day: cleaning it buys little.
    func refills(_ key: String) -> Bool {
        guard let c = all.last(where: { ($0.cleaned?[key] ?? 0) >= GB }), let was = c.cleaned?[key] else { return false }
        return all.contains { $0.t > c.t && $0.t - c.t <= 86400 && Double($0.sizes[key] ?? 0) >= 0.7 * Double(was) }
    }

    static func load(_ url: URL) -> History {
        History(all: (try? JSONDecoder().decode([Snapshot].self, from: Data(contentsOf: url))) ?? [])
    }
    func save(_ url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(all).write(to: url, options: .atomic)
    }
}

/// One git worktree, from the script's "@wt" lines.
struct Worktree: Identifiable, Equatable {
    let kind, path, reason: String
    var id: String { path }
    var name: String {   // "project › copy"
        let c = path.split(separator: "/").map(String.init)
        guard let i = c.firstIndex(of: ".claude"), i > 0, let last = c.last else { return c.suffix(2).joined(separator: " › ") }
        return c[i - 1] + " › " + last
    }
    static let kinds: [(key: String, label: String)] = [   // most worth knowing first
        ("local", "only on this Mac"), ("private", "with private files"), ("work", "with unsaved work"),
        ("ready", "ready to remove"), ("busy", "in use"),
    ]
    static func summary(_ all: [Worktree]) -> String {
        kinds.compactMap { k in
            let n = all.filter { $0.kind == k.key }.count
            return n > 0 ? "\(n) \(k.label)" : nil
        }.joined(separator: " · ")
    }
    static func sorted(_ all: [Worktree]) -> [Worktree] {
        kinds.flatMap { k in all.filter { $0.kind == k.key } }
    }
}

/// A big folder the app measures but never cleans, from "@review" lines.
struct Review: Identifiable, Equatable {
    let name: String, bytes: Int64, path: String
    var id: String { path }
}
