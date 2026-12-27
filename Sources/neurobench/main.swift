import Foundation
import NeuroCore

// Usage: neurobench check
//        neurobench drive|route|road|language [storageKB ramKB bits repeats effort]
//        neurobench tune [all|drive|route|road|language seeds effort rates...]   a rate of 0 means the one in use
//        neurobench hazard [storageKB ramKB bits]
//        neurobench trip [storageKB ramKB bits seeds]
setvbuf(stdout, nil, _IOLBF, 0)
let a = Array(CommandLine.arguments.dropFirst())
func pad(_ s: String, _ n: Int) -> String { s.padding(toLength: n, withPad: " ", startingAt: 0) }

if a.isEmpty || a[0] == "check" {
    var ok = true
    print("Backpropagation vs numerical gradients (worst relative gap)")
    for t in TaskKind.allCases { for f in Family.allCases {
        let e = Lab.gradientError(f, t); if e > 0.03 { ok = false }
        print("  \(pad(t.title, 12)) \(pad(f.title, 12)) \(String(format: "%.4f", e)) \(e <= 0.03 ? "ok" : "FAIL")")
    } }
    print("Same answer inside the working memory each network claims (largest difference)")
    for t in TaskKind.allCases { for f in Family.allCases {
        let e = Lab.leanError(f, t); if e > 1e-4 { ok = false }
        print("  \(pad(t.title, 12)) \(pad(f.title, 12)) \(String(format: "%.6f", e)) \(e <= 1e-4 ? "ok" : "FAIL")")
    } }
    print("Teacher on test roads (mean metres in 60 s, total crashes over 6 roads)")
    let d = Driving.teacherDistance(), c = Driving.teacherCrashes()
    for k in Condition.all { print("  \(pad(k.title, 18)) \(Int(d[k.id]!)) m, \(c[k.id]!) crashes") }
    print("Teacher on road tests (40 attempts each)")
    for t in RoadTest.scored {
        let e = RoadSchool.attempt(t, nil), n = e.filter { $0 == .passed }.count, lax = RoadSchool.attempt(t, nil, careless: true).filter { $0 == .passed }.count
        if n < 39 || (t != .green && lax > 8) { ok = false }
        print("  \(pad(t.title, 18)) \(n)/40   careless driver \(lax)/40  \(Set(e.filter { $0 != .passed }.map(\.rawValue)).sorted().joined(separator: ", "))")
    }
    print("Teacher on sudden hazards")
    func handled(_ o: [HazardOutcome]) -> Int { o.isEmpty ? 0 : 100 * o.filter { $0 == .handled }.count / o.count }
    for k in HazardKind.allCases {
        let d = HazardTrial.drive(k, nil), r = HazardTrial.road(k, nil)
        let ld = handled(HazardTrial.drive(k, nil, careless: true)), lr = handled(HazardTrial.road(k, nil, careless: true))
        if min(handled(d), handled(r)) < 90 || max(ld, lr) > 40 { ok = false }
        print("  \(pad(k.title, 20)) drive \(handled(d))% of \(d.count), road \(handled(r))% of \(r.count); careless driver \(ld)% and \(lr)%")
    }
    print("Teacher on trips across town (\(TripTrial.trips) trips each)")
    for k in TripTrial.kinds {
        let t = TripTrial.teacher(k.id), l = TripTrial.teacher(k.id, careless: true)
        if t.clean < TripTrial.trips - 1 || (["shut", "sudden", "all"].contains(k.id) && l.clean > TripTrial.trips / 2) { ok = false }
        print("  \(pad(k.title, 24)) \(t.clean) clean, average \(Int(t.seconds) / max(1, t.clean)) s and \(Int(t.metres) / max(1, t.clean)) m, \(t.reroutes) reroutes, \(t.turnedBack) turned back, \(t.missedTolls) tolls missed; careless driver \(l.clean) clean")
    }
    print(ok ? "PASS" : "FAIL"); exit(ok ? 0 : 1)
}
if a[0] == "hazard" {
    let n = a.dropFirst().compactMap { Int($0) }, bits = n.count > 2 ? n[2] : 8
    let c = RunConfig(budget: Budget(storage: (n.first ?? 8) * 1024, ram: (n.count > 1 ? n[1] : 3) * 1024, precision: bits == 32 ? .float32 : bits == 4 ? .int4 : .int8))
    for f in Family.allCases { for t in [TaskKind.drive, .road] {
        guard let m = Lab.run(t, f, c)?.models["all"] else { print(pad(f.title, 12), pad(t.title, 11), "does not fit"); continue }
        print(pad(f.title, 12), pad(t.title, 11), HazardKind.allCases.map { k in
            let o = t == .drive ? HazardTrial.drive(k, m) : HazardTrial.road(k, m)
            func n(_ x: HazardOutcome) -> Int { o.filter { $0 == x }.count }
            return "\(k.rawValue) \(n(.handled))/\(o.count) (hit \(n(.hit)) crash \(n(.crashed)) stuck \(n(.stuck)))"
        }.joined(separator: "  "))
    } }
    exit(0)
}
if a[0] == "trip" {
    // Trains driving and route choice for every network, then drives the standard trips.
    let n = a.dropFirst().compactMap { Int($0) }, bits = n.count > 2 ? n[2] : 8
    let c = RunConfig(budget: Budget(storage: (n.first ?? 8) * 1024, ram: (n.count > 1 ? n[1] : 3) * 1024, precision: bits == 32 ? .float32 : bits == 4 ? .int4 : .int8), repeats: 1)
    let seeds = n.count > 3 ? n[3] : 1
    for seed in 1...seeds {
        nonisolated(unsafe) var got = [(report: FamilyReport, tally: TripTrial.Tally, drive: FamilyReport, route: FamilyReport)?](repeating: nil, count: Family.allCases.count)
        let l = NSLock()
        DispatchQueue.concurrentPerform(iterations: Family.allCases.count) { i in
            let f = Family.allCases[i]
            guard let d = Lab.run(.drive, f, c, firstSeed: seed), let r = Lab.run(.route, f, c, firstSeed: seed), let m = d.models["all"] else { return }
            let t = TripTrial.report(f, driver: m, chooser: r.models["all"])
            l.lock(); got[i] = (t.report, t.tally, d.report, r.report); l.unlock()
        }
        for g in got.compactMap({ $0 }) {
            func mean(_ r: FamilyReport, _ t: TaskKind) -> Double { let v = Lab.scenarios(t).compactMap { r.score($0.id) }; return v.reduce(0, +) / Double(max(1, v.count)) }
            print(pad(g.report.family.title, 12), TripTrial.kinds.map { "\($0.id) \(String(format: "%.0f", g.report.score($0.id)!))" }.joined(separator: "  "),
                  "| clean \(g.tally.clean)/\(TripTrial.kinds.count * TripTrial.trips) crashes \(g.tally.crashes) turned back \(g.tally.turnedBack) tolls missed \(g.tally.missedTolls) | driving \(score(mean(g.drive, .drive))) route \(score(mean(g.route, .route))) (\(score(g.drive.trainSeconds)) s, \(score(g.route.trainSeconds)) s)")
        }
    }
    exit(0)
}
func score(_ v: Double) -> String { String(format: "%.1f", v) }
if a[0] == "tune" {
    // The same search for every family: each rate, on every device size, averaged. Test material is never used.
    // Set QUICK=1 to use two device sizes in place of five.
    let sizes = ProcessInfo.processInfo.environment["QUICK"] != nil ? [(8, 3), (32, 8)] : [(3, 1), (8, 3), (16, 5), (32, 8), (128, 32)], seeds = a.count > 2 ? Int(a[2]) ?? 1 : 1
    let rates = a.count > 4 ? a[4...].compactMap { Float($0) } : Trainer.rates, effort = a.count > 3 ? Double(a[3]) ?? 1 : 1
    for t in TaskKind.allCases where a.count < 2 || a[1] == "all" || a[1] == t.rawValue {
        // Set FAMILIES=gru,lstm to search only some of them.
        let only = ProcessInfo.processInfo.environment["FAMILIES"]?.split(separator: ",").compactMap { Family(rawValue: String($0)) } ?? Family.allCases
        let jobs = only.flatMap { f in rates.flatMap { r in sizes.indices.flatMap { s in (1...seeds).map { (f, r, s, $0) } } } }
        nonisolated(unsafe) var got = [(score: Double, hazards: Double)?](repeating: nil, count: jobs.count)
        let guardLock = NSLock()
        // Largest jobs first keeps every core busy to the end.
        let order = jobs.indices.sorted { (jobs[$0].2, jobs[$0].0.index) > (jobs[$1].2, jobs[$1].0.index) }
        DispatchQueue.concurrentPerform(iterations: jobs.count) { i in
            let (f, r, s, seed) = jobs[order[i]]
            let v = Lab.tune(t, f, Budget(storage: sizes[s].0 * 1024, ram: sizes[s].1 * 1024), rate: r, seed: seed, effort: effort)
            guardLock.lock(); got[order[i]] = v; guardLock.unlock()
        }
        for f in only { for r in rates {
            var per: [Double?] = [], hazards: [Double] = []
            for s in sizes.indices {
                let v: [Double] = jobs.indices.filter { jobs[$0].0 == f && jobs[$0].1 == r && jobs[$0].2 == s }.compactMap { got[$0]?.score }
                hazards += jobs.indices.filter { jobs[$0].0 == f && jobs[$0].1 == r && jobs[$0].2 == s }.compactMap { got[$0]?.hazards }
                per.append(v.isEmpty ? nil : v.reduce(0, +) / Double(v.count))
            }
            let fit = per.compactMap { $0 }, mean = fit.reduce(0, +) / Double(max(1, fit.count))
            let cells = per.map { v in v.map { String(format: "%5.1f", $0) } ?? "  -  " }.joined(separator: " ")
            print(pad(t.title, 11), pad(f.title, 12), pad(String(r), 7), String(format: "mean %6.2f  hazards %5.1f  ", mean, hazards.reduce(0, +) / Double(max(1, hazards.count))), cells)
        } }
    }
    exit(0)
}
guard let task = TaskKind(rawValue: a[0]) else { print("unknown task"); exit(2) }
func num(_ i: Int, _ d: Double) -> Double { a.count > i ? Double(a[i]) ?? d : d }
let bits = Int(num(3, 8))
let cfg = RunConfig(budget: Budget(storage: Int(num(1, 32) * 1024), ram: Int(num(2, 8) * 1024), precision: bits == 32 ? .float32 : bits == 4 ? .int4 : .int8),
                    repeats: Int(num(4, 1)), effort: num(5, 1))
nonisolated(unsafe) var outs = [Outcome?](repeating: nil, count: Family.allCases.count)
let lock = NSLock()
DispatchQueue.concurrentPerform(iterations: Family.allCases.count) { i in
    let o = Lab.run(task, Family.allCases[i], cfg)
    lock.lock(); outs[i] = o; lock.unlock()
}
let reps = outs.compactMap { $0?.report }
for r in reps {
    print(pad(r.family.title, 12), r.fits ? "\(pad(r.layout, 30)) \(r.params) params, \(r.footprint.weightBytes) B storage, \(r.footprint.workingBytes) B RAM, \(r.macs) MACs, \(String(format: "%.1f", r.microseconds)) us, trained \(String(format: "%.1f", r.trainSeconds)) s"
        : "does not fit (needs \(r.footprint.weightBytes) B storage, \(r.footprint.workingBytes) B RAM)")
}
if task == .road {
    for r in reps where r.fits {
        var sum: [RoadResult: Int] = [:]
        for (_, e) in r.endings { for (k, n) in e where k != .passed { sum[k, default: 0] += n } }
        print(pad(r.family.title, 12), "failures:", sum.sorted { $0.value > $1.value }.map { "\($0.key.rawValue) \($0.value)" }.joined(separator: ", "))
    }
}
for s in Lab.scenarios(task) {
    let v = Verdict.on(s.id, reps)
    print(pad(s.title, 18), reps.map { r in pad(r.score(s.id).map { String(format: "%6.1f", $0) } ?? "     -", 8) + (task == .drive ? pad(r.crashes[s.id].map { String(format: "(%.1f)", $0) } ?? "", 8) : "") }.joined(),
          v.map { "\($0.clear ? "WINNER" : "tie, leader") \($0.leader.title)\($0.onlyFit ? " (only fit)" : "")" } ?? "none")
}
