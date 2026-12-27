import Foundation

public enum TaskKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case drive, route, road, language
    public var id: String { rawValue }
    public var title: String { ["Driving", "Route choice", "Road tests", "Language"][TaskKind.allCases.firstIndex(of: self)!] }
    public var scoreName: String { ["Clean distance, % of teacher", "Best route chosen, %", "Attempts passed, %", "Commands understood, %"][TaskKind.allCases.firstIndex(of: self)!] }
}

public struct Scenario: Identifiable, Sendable, Hashable {
    public let id: String, title: String, symbol: String, detail: String
}

public struct RunConfig: Sendable {
    public var budget: Budget, repeats = 1, effort: Double = 1
    public init(budget: Budget, repeats: Int = 1, effort: Double = 1) {
        self.budget = budget; self.repeats = repeats; self.effort = effort
    }
}

public struct FamilyReport: Sendable {
    public let family: Family
    public var fits = false
    public var layout = "", params = 0, macs = 0
    public var footprint = Footprint()
    /// Working memory, not storage, keeps this network to less than half the size it could have been.
    public var heldBackByMemory = false
    public var microseconds = 0.0, trainSeconds = 0.0
    /// Matched samples per scenario: index i is the same road or test block for every family.
    public var samples: [String: [Double]] = [:]
    public var crashes: [String: Double] = [:]
    /// How each road-test attempt ended, summed over training runs.
    public var endings: [String: [RoadResult: Int]] = [:]
    public func score(_ id: String) -> Double? { samples[id].map { $0.reduce(0, +) / Double($0.count) } }
}

public struct Outcome {
    public var report: FamilyReport
    /// Trained, quantised networks, keyed by "all".
    public var models: [String: SeqModel] = [:]
}

public struct Verdict: Sendable {
    public let leader: Family, clear: Bool, margin: Double, onlyFit: Bool

    /// Best mean score, called clear only when the lead over the runner-up on the
    /// same roads or test blocks is at least twice its standard error.
    public static func on(_ id: String, _ reports: [FamilyReport]) -> Verdict? {
        let r = reports.filter { $0.fits && $0.score(id) != nil }.sorted { $0.score(id)! > $1.score(id)! }
        guard let a = r.first else { return nil }
        guard r.count > 1 else { return Verdict(leader: a.family, clear: true, margin: 0, onlyFit: true) }
        let d = zip(a.samples[id]!, r[1].samples[id]!).map { $0 - $1 }
        let n = Double(d.count), m = d.reduce(0, +) / n
        let se = (d.reduce(0) { $0 + ($1 - m) * ($1 - m) } / max(1, n - 1) / n).squareRoot()
        return Verdict(leader: a.family, clear: m > 2 * se && m > 0.5, margin: m, onlyFit: false)
    }
}

public enum Driving {
    static let T = 16
    static let shape = TaskShape(input: .dense(features: Car.features), T: T, outputs: 2, readout: .regression)

    /// Drives one road for `seconds`. `policy` nil means the teacher drives.
    /// With `record`, every sensor reading is stored with the teacher's answer.
    static func run(road: Int, _ c: Condition, seconds: Float, policy: Streamer?, start: Float = 0, wobble: Float = 0, varyGoal: Bool = false, surprise: Bool = false,
                    record: ((_ x: [Float], _ y: [Float], _ newSegment: Bool) -> Void)? = nil) -> Car {
        let w = World(trackSeed: road, condition: c), car = Car(world: w, seed: road, s: start)
        var rng = RNG(road &* 17 &+ 3), act = Action(steer: 0, throttle: 0), fresh = true, drift: Float = 0
        var luck = RNG(road &* 23 &+ 31), hazards = 0
        policy?.reset()
        for i in 0..<Int(seconds / Car.dt) {
            if i % Car.controlEvery == 0 {
                if varyGoal, rng.chance(0.012) {
                    car.goal = Goal(lane: Float(rng.int(3) - 1), speed: rng.pick([1, 1, 1, 0.7, 0.4]))
                }
                if varyGoal, rng.chance(0.004) { car.goal.speed = 0 } else if car.goal.speed == 0, rng.chance(0.04) { car.goal.speed = 1 }
                if surprise, car.hazard == nil, luck.chance(HazardSchool.chance),
                   car.drop(luck.pick(HazardKind.allCases), w, id: HazardSchool.firstID + road * 100 + hazards) { hazards += 1 }
                let x = car.sense(w)
                if let record { let t = car.teacher(w); record(x, [t.steer, t.throttle], fresh) }
                if let policy { let o = policy.push(x); act = Action(steer: o[0], throttle: o[1]) } else { act = car.teacher(w) }
                fresh = false
                if wobble > 0 {
                    // Slow random steering errors make the teacher show how to recover.
                    drift = 0.85 * drift + rng.normal() * wobble * 0.5
                    act = Action(steer: act.steer + drift, throttle: act.throttle)
                }
            }
            if car.advance(w, act) { policy?.reset(); fresh = true }
            w.tick(Car.dt)
        }
        return car
    }

    static func collect(_ data: inout SeqData, roads: Range<Int>, policy: Streamer?) {
        let seen = Condition.all.filter { !$0.unseen }
        let extra = Int(Float(roads.count) * HazardSchool.share)
        for r in Array(roads) + (0..<extra).map({ 200_000 + roads.lowerBound + $0 }) {
            var c = seen[r % seen.count], rng = RNG(r + 77)
            c.grip = min(1, c.grip * rng.uniform(0.9, 1.1)); c.range *= rng.uniform(0.9, 1.1)
            var x: [Float] = [], y: [Float] = [], parts: [([Float], [Float])] = []
            _ = run(road: r, c, seconds: 45, policy: policy, start: rng.uniform(0, 300), wobble: policy == nil ? rng.uniform(0, 0.35) : 0.05, varyGoal: true, surprise: r >= 200_000) { sx, sy, new in
                if new, !x.isEmpty { parts.append((x, y)); x = []; y = [] }
                x += sx; y += sy
            }
            for (px, py) in parts + [(x, y)] { data.append(x: px, y: py) }
        }
    }

    static let testRoads = Array(5000..<5006), testSeconds: Float = 60
    /// Teacher distance on each test road, the 100% mark.
    static let par: [String: [Double]] = {
        let cs = Condition.all, n = testRoads.count
        var flat = [Double](repeating: 0, count: cs.count * n)
        flat.withUnsafeMutableBufferPointer { p in
            nonisolated(unsafe) let p = p
            DispatchQueue.concurrentPerform(iterations: cs.count * n) { i in
                p[i] = Double(run(road: testRoads[i % n], cs[i / n], seconds: testSeconds, policy: nil).distance)
            }
        }
        return Dictionary(uniqueKeysWithValues: cs.enumerated().map { ($1.id, Array(flat[$0*n..<($0+1)*n])) })
    }()
    public static func teacherCrashes() -> [String: Int] {
        Dictionary(uniqueKeysWithValues: Condition.all.map { c in (c.id, testRoads.reduce(0) { $0 + run(road: $1, c, seconds: testSeconds, policy: nil).crashes }) })
    }
    public static func teacherDistance() -> [String: Double] { par.mapValues { $0.reduce(0, +) / Double($0.count) } }
}

public enum Lab {
    public static func scenarios(_ t: TaskKind) -> [Scenario] {
        switch t {
        case .drive: return Condition.all.map { Scenario(id: $0.id, title: $0.title, symbol: $0.symbol, detail: $0.detail) }
        case .route: return RouteSchool.kinds.map { Scenario(id: $0.id, title: $0.title, symbol: $0.symbol, detail: $0.detail) }
        case .road: return RoadTest.scored.map { Scenario(id: $0.id, title: $0.title, symbol: $0.symbol, detail: $0.detail) }
        case .language: return Language.conditions.map { Scenario(id: $0.id, title: $0.title, symbol: $0.symbol, detail: $0.detail) }
        }
    }
    static func shape(_ t: TaskKind) -> TaskShape {
        switch t { case .drive: return Driving.shape; case .route: return RouteSchool.shape; case .road: return RoadSchool.shape; case .language: return Language.shape }
    }

    /// What would be built for this budget, without training it.
    public static func plan(_ t: TaskKind, _ f: Family, _ b: Budget) -> FamilyReport {
        var r = FamilyReport(family: f)
        guard let m = SeqModel.largest(f, shape(t), budget: b, seed: 1) else {
            // Report the smallest member so the UI can show what it would have needed.
            r.footprint = SeqModel.make(f, shape(t), width: 4, seed: 1).footprint(b.precision)
            return r
        }
        r.fits = true; r.layout = m.layout; r.params = m.paramCount; r.macs = m.macs; r.footprint = m.footprint(b.precision)
        if r.footprint.weightBytes * 2 < b.storage {
            let free = SeqModel.largest(f, shape(t), budget: Budget(storage: b.storage, ram: .max, precision: b.precision), seed: 1)!
            r.heldBackByMemory = free.paramCount > 2 * m.paramCount
        }
        return r
    }

    /// Trains the largest network of one family that fits, then scores it on every scenario.
    /// Returns nil if cancelled.
    public static func run(_ task: TaskKind, _ f: Family, _ cfg: RunConfig, firstSeed: Int = 1, cancel: @escaping () -> Bool = { false },
                           progress: @escaping (Double, Float) -> Void = { _, _ in }) -> Outcome? {
        var out = Outcome(report: plan(task, f, cfg.budget))
        guard out.report.fits else { return out }
        let t0 = Date()
        let jobs: Double = Double(cfg.repeats)
        var done = 0.0
        let rep: StepReport = { s, n, l in if s % 10 == 0 || s == n { progress((done + Double(s) / Double(n)) / jobs * 0.97, l) } }

        for seed in firstSeed..<(firstSeed + max(1, cfg.repeats)) {
            func fresh() -> SeqModel { SeqModel.largest(f, shape(task), budget: cfg.budget, seed: seed * 101)! }
            var rng = RNG(seed * 13 + 5)
            guard let m = train(task, fresh(), rate: Trainer.rate(f, task), effort: cfg.effort, rng: &rng, cancel: cancel, report: rep) else { return nil }
            m.quantize(cfg.budget.precision)
            switch task {
            case .drive:
                let st = Streamer(m)
                for c in Condition.all {
                    if cancel() { return nil }
                    let par = Driving.par[c.id]!
                    for (i, r) in Driving.testRoads.enumerated() {
                        let car = Driving.run(road: r, c, seconds: Driving.testSeconds, policy: st)
                        out.report.samples[c.id, default: []].append(max(0, 100 * Double(car.distance) / par[i]))
                        out.report.crashes[c.id, default: 0] += Double(car.crashes) / Double(Driving.testRoads.count * cfg.repeats)
                    }
                }
            case .route:
                for k in RouteSchool.kinds { out.report.samples[k.id, default: []] += RouteSchool.score(m, kind: k.id) }
            case .road:
                for t in RoadTest.scored {
                    let ends = RoadSchool.attempt(t, m)
                    out.report.samples[t.id, default: []] += ends.map { $0 == .passed ? 100 : 0 }
                    for e in ends { out.report.endings[t.id, default: [:]][e, default: 0] += 1 }
                }
            case .language:
                for c in Language.conditions { out.report.samples[c.id, default: []] += Language.score(m, kind: c.id, folds: 6) }
            }
            if seed == firstSeed { out.models["all"] = m }
            done += 1
        }
        out.report.trainSeconds = Date().timeIntervalSince(t0)
        out.report.microseconds = latency(out.models.values.first!)
        progress(1, .nan)
        return out
    }

    /// Trains one network. Every family gets the same examples, steps and corrections.
    private static func train(_ task: TaskKind, _ m: SeqModel, rate: Float, effort: Double, tuning: Bool = false, rng: inout RNG,
                              cancel: () -> Bool, report: StepReport) -> SeqModel? {
        if task == .language {
            Language.fit(m, rate: rate, steps: Int(1200 * effort), tuning: tuning, rng: &rng, cancel: cancel, report: report)
            return cancel() ? nil : m
        }
        if task == .route {
            RouteSchool.fit(m, rate: rate, steps: Int(Double(RouteSchool.steps) * effort), rng: &rng, cancel: cancel, report: report)
            return cancel() ? nil : m
        }
        let opt = Adam(m.params), total = Int((task == .drive ? 10800 : 9000) * effort)
        var data = SeqData(F: task == .drive ? Car.features : RoadRun.features, O: 2, T: m.shape.T)
        if task == .drive { Driving.collect(&data, roads: 0..<64, policy: nil); TripSchool.collect(&data, seeds: 0..<48, policy: nil) } else { RoadSchool.collect(&data, seeds: 0..<360, policy: nil) }
        // Three rounds: copy the teacher, then twice drive alone and learn the teacher's corrections.
        for round in 0..<3 {
            if round > 0 {
                if task == .drive {
                    Driving.collect(&data, roads: (round * 100)..<(round * 100 + 32), policy: Streamer(m))
                    TripSchool.collect(&data, seeds: (round * 100)..<(round * 100 + 24), policy: m)
                }
                else { RoadSchool.collect(&data, seeds: (round * 10_000)..<(round * 10_000 + 180), policy: Streamer(m)) }
            }
            Trainer.fit(m, opt, data, from: total * round / 3, to: total * (round + 1) / 3, total: total, batch: Trainer.batch,
                        lr: rate, rng: &rng, cancel: cancel, report: report)
            if cancel() { return nil }
        }
        return m
    }

    /// Score of one learning rate on practice material that is used for neither training nor scoring:
    /// other roads, other attempts, and training phrases held back from this run.
    public static func tune(_ t: TaskKind, _ f: Family, _ b: Budget, rate: Float, seed: Int, effort: Double = 1) -> (score: Double, hazards: Double)? {
        guard let start = SeqModel.largest(f, shape(t), budget: b, seed: 5000 + seed) else { return nil }
        var rng = RNG(seed * 17 + 900)
        let m = train(t, start, rate: rate > 0 ? rate : Trainer.rate(f, t), effort: effort, tuning: true, rng: &rng, cancel: { false }, report: { _, _, _ in })!
        m.quantize(b.precision)
        var all: [Double] = []
        switch t {
        case .drive:
            let st = Streamer(m)
            for c in Condition.all where !c.unseen { for r in 6000..<6003 {
                let par = Driving.run(road: r, c, seconds: 60, policy: nil).distance
                all.append(max(0, 100 * Double(Driving.run(road: r, c, seconds: 60, policy: st).distance / par)))
            } }
        case .route: for k in RouteSchool.kinds { all += RouteSchool.score(m, kind: k.id, tuning: true) }
        case .road: for k in RoadTest.scored { all += RoadSchool.attempt(k, m, from: 600_000).map { $0 == .passed ? 100 : 0 } }
        case .language: for k in ["familiar", "noisy", "negated"] { all += Language.score(m, kind: k, folds: 4, tuning: true) }
        }
        let score = all.reduce(0, +) / Double(all.count)
        if t == .language || t == .route { return (score, score) }
        let h = HazardTrial.stats(t, m, practice: true)
        let safe = 100 * Double(h.count(.handled)) / Double(max(1, h.faced()))
        // For driving, sudden hazards and whole trips count equally.
        return (score, t == .drive ? (safe + TripTrial.practice(m)) / 2 : safe)
    }

    /// Median time for one new prediction on this Mac, in 32-bit arithmetic.
    static func latency(_ m: SeqModel) -> Double {
        let f: () -> Void
        if case .dense(Town.features) = m.shape.input { let x = [[Float](repeating: 0.1, count: Town.features * Town.maxLegs)]; f = { _ = RouteSchool.estimates(x, m) } }
        else if case .dense(let n) = m.shape.input { let s = Streamer(m), x = [Float](repeating: 0.1, count: n); f = { _ = s.push(x) } }
        else { f = { _ = Language.classify("please do not go left go right", m) } }
        var ts: [Double] = []
        for _ in 0..<200 { let a = DispatchTime.now().uptimeNanoseconds; f(); ts.append(Double(DispatchTime.now().uptimeNanoseconds - a) / 1000) }
        return ts.sorted()[100]
    }

    /// Largest gap between a network's normal answer and the one it gives when confined to exactly
    /// the working memory it claims to need. Tries every size a device could be given.
    public static func leanError(_ f: Family, _ t: TaskKind) -> Double {
        let sh = shape(t)
        var r = RNG(21), worst: Float = 0
        for (w, l) in f == .transformer ? [(4, 1), (28, 1), (48, 1), (16, 2), (48, 2)] : [(4, 1), (30, 1), (64, 1)] {
            let m = SeqModel.make(f, sh, width: w, layers: l, seed: w)
            for _ in 0..<5 {
                var x = SeqBatch(B: 1)
                if case .dense(let n) = sh.input { x.dense = Mat(sh.T, n, (0..<(sh.T * n)).map { _ in r.normal() }) }
                else { x.tokens = (0..<sh.T).map { _ in Int32(r.int(40)) } }
                let full = m.forward(x, Tape(recording: false)).array, lean = m.leanPrediction(dense: x.dense?.array, tokens: x.tokens)
                worst = max(worst, zip(full, lean).map { abs($0 - $1) }.max()!)
            }
        }
        return Double(worst)
    }

    /// Largest relative gap between backpropagated and numerically measured gradients.
    /// Median over five random points: a wrong derivative shows at all of them, while a
    /// ReLU that happens to sit on its kink spoils the numerical estimate at only one.
    public static func gradientError(_ f: Family, _ t: TaskKind) -> Double {
        (0..<5).map { gradientError(f, t, point: $0) }.sorted()[2]
    }
    private static func gradientError(_ f: Family, _ t: TaskKind, point: Int) -> Double {
        let sh = shape(t), m = SeqModel.make(f, sh, width: 8, layers: f == .transformer ? 2 : 1, seed: 3 + point), B = 3
        var r = RNG(8 + point), x = SeqBatch(B: B)
        if case .dense(let n) = sh.input { x.dense = Mat(B * sh.T, n, (0..<(B * sh.T * n)).map { _ in r.normal() }) }
        else { x.tokens = (0..<(B * sh.T)).map { _ in Int32(r.int(40)) } }
        let yr = (0..<(B * sh.outputs)).map { _ in r.normal() }, yc = (0..<B).map { _ in Int32(r.int(sh.outputs)) }
        func loss(_ tape: Tape) -> Float { let o = m.forward(x, tape); return sh.readout == .regression ? tape.seedMSE(o, yr) : tape.seedCrossEntropy(o, yc) }
        let tape = Tape(recording: true); _ = loss(tape); tape.backward()
        var worst = 0.0
        for p in m.params {
            // Directional derivative along the gradient: stable in 32-bit arithmetic.
            let g = (0..<p.n).map { p.g[$0] }, norm = g.reduce(0) { $0 + $1 * $1 }.squareRoot(), keep = p.array
            guard norm > 1e-4 else { continue }
            let h: Float = 4e-3
            for i in 0..<p.n { p.d[i] = keep[i] + h * g[i] / norm }; let a = loss(Tape(recording: false))
            for i in 0..<p.n { p.d[i] = keep[i] - h * g[i] / norm }; let b = loss(Tape(recording: false))
            for i in 0..<p.n { p.d[i] = keep[i] }
            worst = max(worst, Double(abs((a - b) / (2 * h) - norm) / max(norm, 0.02)))
        }
        return worst
    }
}
