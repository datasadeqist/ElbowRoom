// Checks for Sources/Smart.swift. Run with `make test`.
import Foundation

var failed = 0
func check(_ ok: Bool, _ what: String) { if !ok { failed += 1; print("FAIL \(what)") } }
let gb = Double(GB), hour = 3600.0
/// Samples every 10 minutes for `hours`, free space from `f(hours since start)` in GB.
func series(_ hours: Double, from t0: Double = 0, _ f: (Double) -> Double) -> [Sample] {
    stride(from: 0, through: hours, by: 1.0 / 6).map { Sample(t: t0 + $0 * hour, free: f($0) * gb) }
}

// A steady disk has no forecast.
check(Forecast(series(24) { _ in 200 }) == nil, "steady")
check(Forecast([]) == nil, "no samples")
// 40 GB an hour, 100 GB left.
let f = Forecast(series(5) { 300 - 40 * $0 })!
check(f.fast && abs(f.bytesPerHour / gb - 40) < 1 && abs(f.hoursLeft - 2.5) < 0.1, "fast fill")
// The old forecast compared with two days ago, so a big clean hid this fast fill.
let cleaned = series(20) { 400 - 19 * $0 } + series(2, from: 20.2 * hour) { 380 - 100 * $0 }
let g = Forecast(cleaned)!
check(g.fast && abs(g.bytesPerHour / gb - 100) < 2, "fast fill after a clean")
// Right after a clean there is nothing to say yet.
check(Forecast(series(20) { 200 - 5 * $0 } + series(0.3, from: 20.2 * hour) { _ in 300 }) == nil, "just cleaned")
// Slow filling reads in days.
let slow = Forecast(series(30) { 200 - 0.5 * $0 })!
check(!slow.fast && slow.text().hasPrefix("Filling about 12 GB a day"), "slow fill: \(slow.text())")
// A build far from full does not cause alarm.
check(Forecast(series(3) { 900 - 5 * $0 }).map { !$0.fast } ?? true, "busy but far from full")

let warn = 30 * GB
check(stage(free: 200 * GB, warn: warn, hoursLeft: nil) == .ok, "ok")
check(stage(free: 200 * GB, warn: warn, hoursLeft: 5) == .soon, "soon")
check(stage(free: 25 * GB, warn: warn, hoursLeft: nil) == .low, "low")
check(stage(free: 4 * GB, warn: warn, hoursLeft: nil) == .critical, "critical")
check(stage(free: 50 * GB, warn: warn, hoursLeft: 1) == .critical, "critical soon")

var h = History()
h.add(Snapshot(t: 0, free: 0, sizes: ["xcode": 8 * GB, "logs": GB]))
h.add(Snapshot(t: 5 * hour, free: 0, sizes: ["xcode": 98 * GB, "logs": GB]))
check(h.growth("xcode", now: 5 * hour)?.bytes == 90 * GB, "growth")
check(h.growth("logs", now: 5 * hour) == nil && h.growth("none", now: 5 * hour) == nil, "no growth")
check(History.text(h.growth("xcode", now: 5 * hour)!) == "+90 GB in 5 hours", "growth text")
check(!h.refills("xcode"), "never cleaned")
h.add(Snapshot(t: 6 * hour, free: 0, sizes: ["xcode": 0], cleaned: ["xcode": 98 * GB]))
check(h.growth("xcode", now: 6 * hour) == nil, "no growth right after a clean")
h.add(Snapshot(t: 20 * hour, free: 0, sizes: ["xcode": 80 * GB]))
check(h.refills("xcode") && h.growth("xcode", now: 20 * hour)?.bytes == 80 * GB, "refills")
h.add(Snapshot(t: 20 * 86400, free: 0, sizes: [:]))
check(h.all.count == 1, "keeps two weeks")

let trees = [Worktree(kind: "ready", path: "/p/app/.claude/worktrees/a", reason: ""), Worktree(kind: "local", path: "/p/app-b", reason: "")]
check(Worktree.summary(trees) == "1 only on this Mac · 1 ready to remove", "summary")
check(trees[0].name == "app › a" && Worktree.sorted(trees)[0].kind == "local", "names and order")

print(failed == 0 ? "Smart.swift: all checks passed" : "\(failed) failed"); exit(failed == 0 ? 0 : 1)
