import Foundation
import simd

/// What someone can put on a road while the cars are driving.
public enum RoadEvent: String, CaseIterable, Identifiable, Sendable {
    case traffic, closure, landslide, ice, toll, car, person, crates
    public var id: String { rawValue }
    private var info: (String, String, String) {
        switch self {
        case .traffic: return ("Heavy traffic", "car.2.fill", "Crawling vehicles. Slows the road to 13 mph")
        case .closure: return ("Road closure", "nosign", "A barrier across the road. Cars must find another route")
        case .landslide: return ("Landslide", "mountain.2.fill", "Rocks across the road. Cars must find another route")
        case .ice: return ("Icy road", "snowflake", "A third of normal grip, and a lower speed")
        case .toll: return ("Toll", "dollarsign.circle.fill", "Cars must stop and pay $2")
        case .car: return (HazardKind.car.title, HazardKind.car.symbol, "Blocks the lane just ahead of each car")
        case .person: return (HazardKind.person.title, HazardKind.person.symbol, "Runs across just ahead of each car")
        case .crates: return (HazardKind.crates.title, HazardKind.crates.symbol, "Drop just ahead of each car")
        }
    }
    public var title: String { info.0 }
    public var symbol: String { info.1 }
    public var detail: String { info.2 }
    public var blocks: Bool { self == .closure || self == .landslide }
    /// The hazard that appears in front of a car on this road, if it is that kind of event.
    public var sudden: HazardKind? { HazardKind(rawValue: rawValue) }
}

public enum TripGoal: String, CaseIterable, Identifiable, Sendable {
    case time, distance
    public var id: String { rawValue }
    public var title: String { self == .time ? "Shortest time" : "Shortest distance" }
}

public struct Place: Identifiable, Sendable { public let id: Int, name: String, pos: V2 }
public struct Road: Identifiable, Sendable {
    public let id: Int, a: Int, b: Int, main: Bool, line: [V2], length: Float
}
/// One road, driven in one direction.
public struct Leg: Hashable, Sendable { public let road: Int, forward: Bool }
public typealias RoadEvents = [Int: Set<RoadEvent>]

/// A made-up town: places joined by roads of different lengths and speeds.
public final class Town: Sendable {
    public let places: [Place], roads: [Road]
    private let out: [[Leg]]
    /// Longest route a network can be shown.
    public static let maxLegs = 12
    static let corner: Float = 22
    /// Speed limits as a share of top speed: 34 mph on main roads and 23 mph on side streets.
    static let sideSpeed: Float = 0.7, trafficSpeed: Float = 0.4, iceSpeed: Float = 0.7
    static let tollWait: Float = 3
    private static let names = ["Harbour", "Old Mill", "Station", "Lighthouse", "Market", "Library", "Museum", "Stadium", "Hospital", "Town Hall",
                                "School", "Bakery", "Theatre", "Park Gate", "Clock Tower", "Garden", "Airport", "Castle", "Farm Shop", "Observatory"]

    public init(seed: Int) {
        var r = RNG(seed &* 389 &+ 71)
        let cols = 5, rows = 4
        var xs: [Float] = [0], zs: [Float] = [0]
        for _ in 1..<cols { xs.append(xs.last! + r.uniform(135, 195)) }
        for _ in 1..<rows { zs.append(zs.last! + r.uniform(130, 180)) }
        let mid = V2(xs.last!, zs.last!) / 2
        let p = (0..<rows * cols).map { i in V2(xs[i % cols] + r.uniform(-13, 13), zs[i / cols] + r.uniform(-13, 13)) - mid }
        places = p.enumerated().map { Place(id: $0, name: Town.names[$0], pos: $1) }
        let mainRow = r.int(rows), mainCol = 1 + r.int(cols - 2), ring = r.chance(0.5) ? 0 : cols - 1
        var pairs: [(Int, Int, Bool)] = []
        for i in 0..<rows * cols {
            if i % cols < cols - 1 { pairs.append((i, i + 1, i / cols == mainRow || i / cols == (mainRow + 2) % rows)) }
            if i / cols < rows - 1 { pairs.append((i, i + cols, i % cols == mainCol || i % cols == ring)) }
        }
        // Leave some roads out, so that no two routes are alike, but give every place at least two.
        var degree = [Int](repeating: 0, count: p.count); for q in pairs { degree[q.0] += 1; degree[q.1] += 1 }
        for _ in 0..<40 where pairs.count > 26 {
            let k = r.int(pairs.count), q = pairs[k]
            if !q.2, degree[q.0] > 2, degree[q.1] > 2 { degree[q.0] -= 1; degree[q.1] -= 1; pairs.remove(at: k) }
        }
        roads = pairs.enumerated().map { i, q in
            let a = p[q.0], b = p[q.1], L = simd_distance(a, b), d = (b - a) / L, n = Track.right(d), bow = r.uniform(-9, 9), c = Town.corner
            // Bends sideways between the junctions, and runs straight into them.
            let line: [V2] = (0...Int(L)).map { k in
                let x = L * Float(k) / Float(Int(L)), u = max(0, min(1, (x - c) / (L - 2 * c))), s = sin(.pi * u)
                return a + d * x + n * (bow * s * s)
            }
            return Road(id: i, a: q.0, b: q.1, main: q.2, line: line, length: zip(line, line.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) })
        }
        var o = [[Leg]](repeating: [], count: p.count)
        for q in roads { o[q.a].append(Leg(road: q.id, forward: true)); o[q.b].append(Leg(road: q.id, forward: false)) }
        out = o
    }
    public func start(_ l: Leg) -> Int { l.forward ? roads[l.road].a : roads[l.road].b }
    public func end(_ l: Leg) -> Int { l.forward ? roads[l.road].b : roads[l.road].a }
    public func line(_ l: Leg) -> [V2] { l.forward ? roads[l.road].line : roads[l.road].line.reversed() }
    private func heading(_ l: Leg, atEnd: Bool) -> V2 {
        let q = roads[l.road].line, n = q.count - 1
        let v = l.forward == atEnd ? q[n] - q[n-1] : q[1] - q[0]
        return simd_normalize(l.forward ? v : -v)
    }
    /// Angle turned through between two legs, in right angles.
    public func turn(_ a: Leg, _ b: Leg) -> Float { acos(max(-1, min(1, simd_dot(heading(a, atEnd: true), heading(b, atEnd: false))))) / (.pi / 2) }
    public func length(_ r: [Leg]) -> Float { r.reduce(0) { $0 + roads[$1.road].length } }

    // MARK: Routes

    /// Every route that visits no place twice, up to `limit` metres.
    private func routes(from: Int, to: Int, after: Leg?, limit: Float, avoiding: (Int) -> Bool) -> [[Leg]] {
        var found: [[Leg]] = [], seen = [Bool](repeating: false, count: places.count), path: [Leg] = []
        let goal = places[to].pos
        func visit(_ n: Int, _ last: Leg?, _ sofar: Float) {
            if n == to { found.append(path); return }
            guard path.count < Town.maxLegs else { return }
            seen[n] = true
            for l in out[n] {
                let m = end(l), d = sofar + roads[l.road].length
                if seen[m] || avoiding(l.road) || d + simd_distance(places[m].pos, goal) > limit { continue }
                if let last, last.road == l.road || turn(last, l) > 1.25 { continue }
                path.append(l); visit(m, l, d); path.removeLast()
            }
            seen[n] = false
        }
        // A car that has just come from a place may not turn straight round, but may pass it again later.
        visit(from, after, 0)
        return found
    }
    /// Up to seven different routes, shortest first. They include tempting ones that are blocked or
    /// jammed, and always the best open route for each goal, so choosing well is up to the network.
    public func options(from: Int, to: Int, after: Leg? = nil, events: RoadEvents) -> [[Leg]] {
        guard from != to else { return [] }
        func shut(_ r: Int) -> Bool { events[r]?.contains(where: \.blocks) ?? false }
        let near = simd_distance(places[from].pos, places[to].pos)
        var all = routes(from: from, to: to, after: after, limit: near * 1.9 + 150, avoiding: { _ in false })
        if !all.contains(where: { !$0.contains { shut($0.road) } }) { all += routes(from: from, to: to, after: after, limit: .infinity, avoiding: shut) }
        guard !all.isEmpty else { return [] }
        let open = all.filter { !$0.contains { shut($0.road) } }
        var pick: [[Leg]] = []
        func add(_ r: [Leg]?) { if let r, !pick.contains(r) { pick.append(r) } }
        func best(_ a: [[Leg]], _ g: TripGoal, _ e: RoadEvents) -> [Leg]? {
            a.map { ($0, cost($0, g, e, after: after)) }.min { $0.1 < $1.1 }?.0
        }
        for g in TripGoal.allCases { add(best(open, g, events)); add(best(all, g, [:])) }
        // Fill up with routes that mostly use other roads.
        for r in all.map({ ($0, cost($0, .time, [:], after: after)) }).sorted(by: { $0.1 < $1.1 }).map(\.0) where pick.count < 6 {
            let roads = Set(r.map(\.road))
            if pick.allSatisfy({ p in length(r.filter { l in p.contains { $0.road == l.road } }) < 0.6 * length(r) }) && !roads.isEmpty { add(r) }
        }
        return pick.sorted { length($0) < length($1) }
    }
    public func connected(_ a: Int, _ b: Int, events: RoadEvents) -> Bool {
        a == b || !routes(from: a, to: b, after: nil, limit: .infinity, avoiding: { events[$0]?.contains(where: \.blocks) ?? false }).isEmpty
    }

    /// Seconds to drive one leg, as a satnav would estimate it.
    func seconds(_ l: Leg, turn: Float, _ e: Set<RoadEvent>) -> Float {
        let q = roads[l.road]
        var v: Float = q.main ? 1 : Town.sideSpeed, t = turn * (q.main ? 2.6 : 1.4)
        if e.contains(.ice) { v = min(v, Town.iceSpeed) }
        if e.contains(.traffic) { v = min(v, Town.trafficSpeed) }
        if e.contains(.toll) { t += Town.tollWait + 7 }
        if e.contains(where: { $0.sudden != nil }) { t += 2.5 }
        return t + q.length / (v * Car.topSpeed)
    }
    public func seconds(_ r: [Leg], _ e: RoadEvents, after: Leg? = nil) -> Float {
        var last = after, t: Float = 0
        for l in r { t += seconds(l, turn: last.map { turn($0, l) } ?? 0, e[l.road] ?? []); last = l }
        return t
    }
    public func blocked(_ r: [Leg], _ e: RoadEvents) -> Bool { r.contains { e[$0.road]?.contains(where: \.blocks) ?? false } }
    /// What the networks learn to estimate: about 1 for a long trip, and more for each blocked road.
    func cost(_ r: [Leg], _ g: TripGoal, _ e: RoadEvents, after: Leg? = nil) -> Float {
        let shut = r.filter { e[$0.road]?.contains(where: \.blocks) ?? false }.count
        return (g == .time ? seconds(r, e, after: after) / 60 : length(r) / 700) + 1.5 * Float(min(2, shut))
    }
    static let features = 10
    /// A route as the networks see it: one row per road, ending with the last road.
    func describe(_ r: [Leg], _ g: TripGoal, _ e: RoadEvents, after: Leg? = nil) -> [Float] {
        var x = [Float](repeating: 0, count: (Town.maxLegs - min(Town.maxLegs, r.count)) * Town.features), last = after
        for l in r.suffix(Town.maxLegs) {
            let q = roads[l.road], ev = e[l.road] ?? []
            func on(_ b: Bool) -> Float { b ? 1 : 0 }
            x += [1, q.length / 200, on(q.main), last.map { turn($0, l) } ?? 0, on(ev.contains(.traffic)), on(ev.contains(.ice)), on(ev.contains(.toll)),
                  on(ev.contains(where: \.blocks)), on(ev.contains { $0.sudden != nil }), g == .time ? 1 : -1]
            last = l
        }
        return x
    }

    // MARK: Driving line

    private func curve(_ from: Leg, _ to: Leg, _ p0: V2, _ p1: V2) -> [V2] {
        let d0 = heading(from, atEnd: true), d1 = heading(to, atEnd: false)
        let a = max(0.02, turn(from, to) * .pi / 2), R = Town.corner / tan(a / 2), h = 4 / 3 * tan(a / 4) * R
        return (1..<40).map { k in
            let u = Float(k) / 40, v = 1 - u
            let A: V2 = p0 * (v * v * v), B: V2 = (p0 + d0 * h) * (3 * v * v * u), C: V2 = (p1 - d1 * h) * (3 * v * u * u), D: V2 = p1 * (u * u * u)
            return A + B + C + D
        }
    }
    /// Every curve a car can drive through the junctions, for drawing the tarmac.
    public var corners: [[V2]] {
        let c = Int(Town.corner)
        return places.flatMap { p in arrivals(p.id).flatMap { a in out[p.id].compactMap { b -> [V2]? in
            guard a.road < b.road, turn(a, b) <= 1.25 else { return nil }
            let x = Array(line(a).dropLast(c)).last!, y = line(b)[c]
            return [x] + curve(a, b, x, y) + [y]
        } } }
    }
    /// The part of a road between its junctions.
    public func open(_ road: Int) -> [V2] { Array(roads[road].line.dropFirst(Int(Town.corner)).dropLast(Int(Town.corner))) }

    /// The road centre along a route, with rounded corners. `starts` is where each leg begins, and
    /// the final entry is the destination. A stretch is added before and after for the sensors.
    func track(_ r: [Leg]) -> (track: Track, starts: [Float]) {
        var raw: [V2] = [], marks: [V2] = []
        let c = Int(Town.corner)
        for (i, l) in r.enumerated() {
            var q = line(l)
            if i == 0 { let d = heading(l, atEnd: false); marks.append(q[0]); raw += (1...14).reversed().map { q[0] - d * Float($0) } }
            else {
                // A smooth curve from the end of the last road to the start of this one.
                q.removeFirst(c)
                let arc = curve(r[i-1], l, raw.last!, q[0])
                marks.append(arc[19]); raw += arc
            }
            if i < r.count - 1 { q.removeLast(c) }
            raw += q
        }
        let d = heading(r.last!, atEnd: true), e = raw.last!
        marks.append(e); raw += (1...45).map { e + d * Float($0) }
        let t = Track(path: raw)
        var from = 0
        return (t, marks.map { m in
            // Marks come in order along the path.
            let i = (from..<t.count).min { simd_distance_squared(t.pts[$0], m) < simd_distance_squared(t.pts[$1], m) }!
            from = i; return Float(i) * t.ds
        })
    }
}

/// Teaches the networks to judge routes in towns that are not used in any test.
public enum RouteSchool {
    static let steps = 3000, batch = 96
    static let shape = TaskShape(input: .dense(features: Town.features), T: Town.maxLegs, outputs: 1, readout: .regression)
    public static let kinds: [(id: String, title: String, symbol: String, detail: String)] = [
        ("open", "Open roads", "road.lanes", "No events. The quickest route is not always the shortest"),
        ("jams", "Heavy traffic", "car.2.fill", "Traffic on some roads. It matters for time, not for distance"),
        ("shut", "Closures and landslides", "nosign", "Some of the best roads are blocked"),
        ("costs", "Ice, tolls and hazards", "snowflake", "Roads that are open but slower"),
        ("mixed", "Everything at once", "square.stack.3d.up.fill", "Any mix of events"),
    ]
    struct Question { let rows: [[Float]], costs: [Float] }

    static func events(_ kind: String, _ t: Town, near route: [Leg], _ r: inout RNG) -> RoadEvents {
        var e: RoadEvents = [:]
        let pool: [RoadEvent] = kind == "jams" ? [.traffic] : kind == "shut" ? [.closure, .landslide] : kind == "costs" ? [.ice, .toll, .car, .person, .crates] : RoadEvent.allCases
        guard kind != "open" else { return e }
        for _ in 0..<(1 + r.int(5)) {
            let road = r.chance(0.6) ? r.pick(route).road : r.int(t.roads.count)
            e[road, default: []].insert(r.pick(pool))
        }
        return e
    }
    static func question(_ t: Town, _ kind: String, _ r: inout RNG) -> Question {
        while true {
            let a = r.int(t.places.count), b = r.int(t.places.count), g: TripGoal = r.chance(0.5) ? .time : .distance
            guard a != b, let first = t.options(from: a, to: b, events: [:]).first, first.count > 1 || r.chance(0.2) else { continue }
            // Half the questions come part-way through a trip, when the car arrives along another road.
            let e = events(kind, t, near: first, &r), after = r.chance(0.5) ? t.arrivals(a).randomElement(using: &r) : nil
            let o = t.options(from: a, to: b, after: after, events: e)
            guard o.count > 1 else { continue }
            return Question(rows: o.map { t.describe($0, g, e, after: after) }, costs: o.map { t.cost($0, g, e, after: after) })
        }
    }
    /// The same questions for every network.
    private static func make(towns: Range<Int>, each: Int) -> [Question] {
        let n = towns.count
        nonisolated(unsafe) var got = [[Question]](repeating: [], count: n)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: n) { i in
            let t = Town(seed: towns.lowerBound + i); var r = RNG(towns.lowerBound * 7 + i)
            let q = (0..<each).map { k in question(t, kinds[k % kinds.count].id, &r) }
            lock.lock(); got[i] = q; lock.unlock()
        }
        return got.flatMap { $0 }
    }
    static let lessons = make(towns: 100..<160, each: 60)

    static func fit(_ m: SeqModel, rate: Float, steps: Int, rng: inout RNG, cancel: () -> Bool, report: StepReport) {
        let opt = Adam(m.params), n = Town.features * Town.maxLegs, all = lessons.flatMap { q in zip(q.rows, q.costs).map { ($0, $1) } }
        for s in 0..<steps {
            if cancel() { return }
            var x: [Float] = [], y: [Float] = []; x.reserveCapacity(batch * n)
            for _ in 0..<batch { let (a, b) = all[rng.int(all.count)]; x += a; y.append(b) }
            opt.zero()
            let tape = Tape(recording: true)
            let loss = tape.seedMSE(m.forward(SeqBatch(B: batch, dense: Mat(batch * Town.maxLegs, Town.features, x)), tape), y)
            tape.backward()
            opt.step(lr: rate * Trainer.schedule(s, steps))
            report(s + 1, steps, loss)
        }
    }
    static func estimates(_ rows: [[Float]], _ m: SeqModel) -> [Float] {
        m.forward(SeqBatch(B: rows.count, dense: Mat(rows.count * Town.maxLegs, Town.features, rows.flatMap { $0 })), Tape(recording: false)).array
    }
    /// The route a network rates best. nil asks the teacher, who knows the true costs.
    static func choose(_ o: [[Leg]], _ t: Town, _ g: TripGoal, _ e: RoadEvents, after: Leg?, _ m: SeqModel?) -> Int {
        let v = m.map { estimates(o.map { t.describe($0, g, e, after: after) }, $0) } ?? o.map { t.cost($0, g, e, after: after) }
        return v.indices.min { v[$0] < v[$1] }!
    }
    /// Percent of choices within 2% of the best route, in six blocks of 40 from unseen towns.
    static func score(_ m: SeqModel, kind: String, tuning: Bool = false) -> [Double] {
        let base = tuning ? 300 : 400
        return (0..<6).map { f in
            let t = Town(seed: base + f); var r = RNG(base * 9 + f)
            let ok = (0..<40).filter { _ in
                let q = question(t, kind, &r), v = estimates(q.rows, m)
                return q.costs[v.indices.min { v[$0] < v[$1] }!] <= q.costs.min()! * 1.02
            }.count
            return Double(ok) / 0.4
        }
    }
}
extension Town {
    /// Legs that end at a place.
    func arrivals(_ n: Int) -> [Leg] { roads.flatMap { q -> [Leg] in (q.b == n ? [Leg(road: q.id, forward: true)] : []) + (q.a == n ? [Leg(road: q.id, forward: false)] : []) } }
}
