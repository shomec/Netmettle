import Foundation
import simd

public enum TripEnd: Sendable { case arrived, outOfTime, noRoute }

/// One car's drive from A to B. The car chooses its own route and steers itself; the map tells every
/// car about the same events at the same moment.
public final class TripRun {
    public static let timeLimit: Float = 300, tollFine: Float = 10
    public let town: Town, from: Int, to: Int, goal: TripGoal
    public private(set) var car: Car, world: World
    public private(set) var legs: [Leg] = [], at = 0
    /// The route chosen at the start.
    public let firstRoute: [Leg]
    /// Where each leg begins along the driving line, then the destination.
    public private(set) var starts: [Float] = []
    /// The driver's own clock. It starts when the car is released and includes time lost to crashes.
    public private(set) var clock: Float = 0
    public private(set) var end: TripEnd?
    public private(set) var tolls = 0, missedTolls = 0, reroutes = 0, turnedBack = 0
    /// What a spoken command changed, if anything.
    public var said = Goal(lane: 1, speed: 1)
    public private(set) var note: String?
    public private(set) var events: RoadEvents
    /// The weather and light, which can change during a trip.
    public var base: Condition
    private let driver: Streamer?, chooser: SeqModel?, careless: Bool
    private var action = Action(steer: 0, throttle: 0), ticks = 0, replan = false
    private let seed: Int
    /// Blocked roads this car has already driven past the block on, and roads it found shut the hard way.
    private var through: Set<Int> = [], foundShut: Set<Int> = []
    private var met: Set<Int> = [], paid: Set<Int> = [], waited: Float = 0, jam: (road: Int, since: Float)?, nextID: Int
    private var fresh = true
    private var luck: RNG, drift: Float = 0

    public init(town: Town, from: Int, to: Int, goal: TripGoal, events: RoadEvents = [:], condition: Condition, driver: SeqModel?, chooser: SeqModel?, careless: Bool = false, seed: Int, delay: Float = 0) {
        self.town = town; self.from = from; self.to = to; self.goal = goal; self.events = events; self.careless = careless
        base = condition; self.driver = driver.map(Streamer.init); self.chooser = chooser; nextID = seed * 100; self.seed = seed
        luck = RNG(seed &* 23 &+ 31)
        let first = Self.pick(town, from, to, nil, goal, events, chooser, careless)
        let (t, s) = first.map(town.track) ?? town.track([town.arrivals(from)[0]])
        world = World(track: t, condition: condition); legs = first ?? []; firstRoute = legs; starts = s
        car = Car(world: world, seed: seed, s: s[0], lateral: 2.4, hold: 1 + delay)
        car.goal = said
        if first == nil { end = .noRoute }
    }
    /// A careless driver takes the shortest road and never looks at the events.
    private static func pick(_ t: Town, _ a: Int, _ b: Int, _ after: Leg?, _ g: TripGoal, _ e: RoadEvents, _ m: SeqModel?, _ careless: Bool) -> [Leg]? {
        let o = t.options(from: a, to: b, after: after, events: e)
        guard !o.isEmpty else { return nil }
        return careless ? o[0] : o[RouteSchool.choose(o, t, g, e, after: after, m)]
    }
    public var started: Bool { car.hold <= 0 || clock > 0 }
    public var arrived: Bool { end == .arrived }
    public var clean: Bool { arrived && car.crashes == 0 }
    /// Metres along the chosen route still to go.
    public var remaining: Float { max(0, (starts.last ?? 0) - car.s) }
    public var road: Int? { legs.isEmpty ? nil : legs[at].road }
    private var routeAhead: [Leg] { legs.isEmpty ? [] : Array(legs[(at + 1)...]) }

    /// Tells the car that the map has changed.
    public func setEvents(_ e: RoadEvents) {
        guard e != events else { return }
        let old = events; events = e; replan = true
        for r in Set(e.keys).union(old.keys) {
            let was = old[r] ?? [], now = e[r] ?? []
            if was.contains(.toll) != now.contains(.toll) { paid.remove(r) }
            if was.contains(where: { $0.sudden != nil }), !now.contains(where: { $0.sudden != nil }) { met.remove(r) }
            if !now.contains(where: \.blocks) { through.remove(r); foundShut.remove(r) }
            // Too late to stop for a block that lands right in front of the car, or behind it.
            if now.contains(where: \.blocks), !was.contains(where: \.blocks), !legs.isEmpty, legs[at].road == r, middle - car.s < 16 { through.insert(r) }
        }
        // A car still waiting at A can simply choose again.
        if !started, !legs.isEmpty, let next = Self.pick(town, from, to, nil, goal, e, chooser, careless) {
            replan = false; through = []
            if next != legs {
                reroutes += 1; relay(next); at = 0
                car = Car(world: world, seed: seed, s: starts[0], lateral: 2.4, hold: car.hold); car.goal = said
            }
        }
        // The jam on a road the car is already on starts from here.
        if jam != nil, !(e[jam!.road]?.contains(.traffic) ?? false) { jam = nil }
        layTraffic()
    }
    /// Barriers and toll booths stand half way along a road.
    private var middle: Float { (starts[at] + starts[at + 1]) / 2 }
    private func has(_ leg: Int, _ k: RoadEvent) -> Bool { leg < legs.count && (events[legs[leg].road]?.contains(k) ?? false) }
    private func blockedAhead(_ leg: Int) -> Bool { leg < legs.count && !through.contains(legs[leg].road) && (events[legs[leg].road]?.contains(where: \.blocks) ?? false) }

    /// Puts a sudden hazard just ahead of this car. False when there is no clear road for it yet.
    public func drop(_ k: HazardKind, id: Int) -> Bool {
        guard end == nil, !legs.isEmpty else { return false }
        var limit = starts.last! - 12
        for i in at..<legs.count { let m = (starts[i] + starts[i+1]) / 2
            if m > car.s, blockedAhead(i) || has(i, .toll) && !paid.contains(legs[i].road) { limit = min(limit, m - 40); break } }
        return car.drop(k, world, id: id, before: limit)
    }

    private func relay(_ r: [Leg]) {
        let (t, s) = town.track(r)
        legs = r; starts = s
        world = World(track: t, condition: world.condition, time: world.time)
    }
    /// Crawling vehicles keep to their lane. They set off when the car arrives, so every car meets the same jam.
    private func layTraffic() {
        world.obstacles = []
        for i in legs.indices where i >= at && i <= at + 1 && has(i, .traffic) && !blockedAhead(i) {
            let on = jam?.road == legs[i].road, L = starts[i+1] - starts[i]
            var r = RNG(legs[i].road * 2 + (legs[i].forward ? 1 : 0))
            for k in 0..<4 {
                let s = starts[i] + 34 + Float(k) * 30
                guard s < starts[i] + L - 50 else { break }
                // Leave the toll booth clear.
                if has(i, .toll), abs(s - starts[i] - L / 2) < 24 { continue }
                let v: Float = 1
                world.obstacles.append(Obstacle(s0: s + (on ? v * (world.time - jam!.since) : 0) - v * (on ? world.time : 0), lateral: r.uniform(2, 2.6), speed: on ? v : 0))
            }
        }
    }

    /// Ten times a second: where am I, what is the speed here, and does the route still make sense?
    private func manage() {
        while at + 1 < legs.count, car.s >= starts[at + 1] { at += 1; waited = 0; layTraffic() }
        if car.s >= starts.last! { end = .arrived; return }
        let leg = legs[at], here = events[leg.road] ?? [], s = car.s
        if here.contains(.traffic), jam?.road != leg.road, s > starts[at] + 4 { jam = (leg.road, world.time); layTraffic() }

        // The ice lies between the corners.
        var c = base; c.obstacles = 0
        if here.contains(.ice), s > starts[at] + 26, s < starts[at + 1] - 34 { c.grip = min(c.grip, 0.36) }
        world.condition = c

        // Speed limits come from the map. The car has to hold to them itself.
        var v: Float = town.roads[leg.road].main ? 1 : Town.sideSpeed
        if here.contains(.ice) { v = min(v, Town.iceSpeed) }
        if here.contains(.traffic) { v = min(v, Town.trafficSpeed) }
        let d = middle - s
        note = nil
        if blockedAhead(at), !careless || d < 6 {
            if d < 50 { v = min(v, Town.trafficSpeed); note = "Road blocked ahead" }
            if d < 20 { v = 0 }
            if d < 3, !car.turningRound { car.hitBarrier(); driver?.reset(); fresh = true; turnBack(); return }
            if d < 20, car.speed < 0.8, car.hold <= 0 { turnBack(); return }
        } else if here.contains(.toll), !paid.contains(leg.road), !careless {
            if d < 45, d > -2 { v = min(v, Town.trafficSpeed) }
            if d < 11, d > -2 {
                v = 0; note = "Paying the toll"
                if car.speed < 0.8 { waited += 0.1 }
                if waited >= Town.tollWait { paid.insert(leg.road); tolls += 1; v = Town.trafficSpeed; note = nil }
            }
            if d <= -2 { paid.insert(leg.road); if d > -20 { missedTolls += 1; clock += TripRun.tollFine } }
        }
        car.goal = Goal(lane: said.lane, speed: min(v, said.speed))

        if let k = here.compactMap(\.sudden).min(by: { $0.rawValue < $1.rawValue }), !met.contains(leg.road), s > starts[at] + 20 {
            nextID += 1
            if drop(k, id: nextID) { met.insert(leg.road) }
        }
        // Choose again only where there is time to act on it: between corners, and well before the next one.
        if replan, !blockedAhead(at), s > starts[at] + (at == 0 ? 0 : Town.corner + 2), starts[at + 1] - s > 45 {
            replan = false
            let node = town.end(leg)
            guard node != to, !careless else { return }
            guard let next = choose(node, after: leg) else { return }
            if next != routeAhead {
                reroutes += 1
                let keep = max(0, at - 1)
                let behind = Array(legs[keep...at])
                relay(behind + next); at -= keep
                car.follow(world); layTraffic()
            }
        }
    }
    private func choose(_ node: Int, after: Leg?) -> [Leg]? {
        var known = events
        for r in foundShut { known[r, default: []].insert(.closure) }
        return Self.pick(town, node, to, after, goal, known, chooser, careless).flatMap { r in
            // A car does not try a road again once it has found it shut.
            if r.contains(where: { foundShut.contains($0.road) }) {
                let o = town.options(from: node, to: to, after: after, events: known).filter { !$0.contains { foundShut.contains($0.road) } }
                return o.isEmpty ? nil : o[RouteSchool.choose(o, town, goal, known, after: after, chooser)]
            }
            return r
        }
    }
    private func turnBack() {
        let leg = legs[at], back = Leg(road: leg.road, forward: !leg.forward), node = town.end(back)
        turnedBack += 1; foundShut.insert(leg.road); replan = false
        guard node == to || choose(node, after: back) != nil else { end = .noRoute; return }
        relay([back] + (node == to ? [] : choose(node, after: back)!))
        // The block is now behind the car.
        at = 0; through.insert(leg.road); jam = nil
        car.turnRound(world); driver?.reset(); fresh = true; layTraffic()
    }

    /// Advances one physics step. `record` gets each reading with the teacher's answer.
    public func step() { step(wobble: 0, record: nil) }
    func step(wobble: Float, record: ((_ x: [Float], _ y: [Float], _ newSegment: Bool) -> Void)?) {
        guard end == nil else { return }
        if ticks % Car.controlEvery == 0, car.hold <= 0, !car.turningRound {
            manage()
            guard end == nil else { return }
            if !car.turningRound, car.hold <= 0 {
                let x = car.sense(world)
                if let record { let t = car.teacher(world); record(x, [t.steer, t.throttle], fresh) }
                fresh = false
                if let d = driver { let o = d.push(x); action = Action(steer: o[0], throttle: o[1]) } else { action = car.teacher(world, careless: careless) }
                if wobble > 0 { drift = 0.85 * drift + luck.normal() * wobble * 0.5; action = Action(steer: action.steer + drift, throttle: action.throttle) }
            }
        }
        if started { clock += Car.dt }
        if car.advance(world, action) { driver?.reset(); fresh = true }
        world.tick(Car.dt); ticks += 1
        if clock > TripRun.timeLimit { end = .outOfTime }
    }
    var random: RNG { get { luck } set { luck = newValue } }
}

/// Which car did best: only one that arrives without a crash can win.
public enum TripRank {
    public static func better(_ a: TripRun, _ b: TripRun) -> Bool {
        func grade(_ r: TripRun) -> Int { r.clean ? 0 : r.arrived ? 1 : 2 }
        if grade(a) != grade(b) { return grade(a) < grade(b) }
        guard a.arrived else { return a.remaining < b.remaining }
        // Two cars on the same roads cover the same distance to within a few metres, so time settles it.
        if a.goal == .distance, abs(a.car.distance - b.car.distance) > 10 { return a.car.distance < b.car.distance }
        return a.clock < b.clock
    }
}

/// The same planned trips for every network, in towns that are used for nothing else.
public enum TripTrial {
    public static let kinds: [Scenario] = [
        .init(id: "clear", title: "Clear run", symbol: "sun.max.fill", detail: "No events"),
        .init(id: "traffic", title: "Heavy traffic", symbol: "car.2.fill", detail: "Jams on the way, one appearing during the drive"),
        .init(id: "shut", title: "Closures and landslides", symbol: "nosign", detail: "One road shut at the start and another during the drive"),
        .init(id: "ice", title: "Icy roads", symbol: "snowflake", detail: "Half the roads are icy"),
        .init(id: "sudden", title: "Sudden hazards", symbol: "exclamationmark.triangle.fill", detail: "Crates, broken-down cars and people on most roads"),
        .init(id: "toll", title: "Tolls", symbol: "dollarsign.circle.fill", detail: "Tolls on the way"),
        .init(id: "night", title: "Night", symbol: "moon.stars.fill", detail: "Poor lighting: sensors see 20 m"),
        .init(id: "all", title: "Everything at night", symbol: "square.stack.3d.up.fill", detail: "Every kind of event, in the dark"),
    ]
    public static let trips = 20
    struct Plan { let town: Town, from: Int, to: Int, goal: TripGoal, first: RoadEvents, later: RoadEvents, when: Float, condition: Condition, seed: Int }

    static func plan(_ kind: String, _ i: Int, base: Int) -> Plan {
        let t = Town(seed: base + i); var r = RNG(base + i * 31 + kind.count * 7)
        var a = 0, b = 0, route: [Leg] = []
        while route.count < 3 || route.count > 7 {
            a = r.int(t.places.count); b = r.int(t.places.count)
            guard a != b else { continue }
            let o = t.options(from: a, to: b, events: [:]); route = o.isEmpty ? [] : o[0]
        }
        let goal: TripGoal = i % 2 == 0 ? .time : .distance
        route = t.options(from: a, to: b, events: [:]).min { t.cost($0, goal, [:]) < t.cost($1, goal, [:]) }!
        var first: RoadEvents = [:], later: RoadEvents
        func put(_ road: Int, _ k: RoadEvent, _ e: inout RoadEvents) {
            var n = e; n[road, default: []].insert(k)
            if !k.blocks || t.connected(a, b, events: n) { e = n }
        }
        let suddens: [RoadEvent] = [.car, .person, .crates]
        switch kind {
        case "traffic": put(r.pick(route).road, .traffic, &first); put(r.int(t.roads.count), .traffic, &first)
        case "shut": put(r.pick(route).road, .closure, &first)
        case "ice": for q in t.roads where r.chance(0.5) { put(q.id, .ice, &first) }
        case "sudden": for q in t.roads where r.chance(0.7) { put(q.id, r.pick(suddens), &first) }
        case "toll": for _ in 0..<2 { put(r.pick(route).road, .toll, &first) }
        case "all": for q in t.roads where r.chance(0.4) { put(q.id, r.pick(RoadEvent.allCases.filter { !$0.blocks }), &first) }; put(r.pick(route).road, .closure, &first)
        default: break
        }
        later = first
        // Something changes on the road ahead while the cars are under way.
        let ahead = route.dropFirst(2).randomElement(using: &r)!.road
        switch kind {
        case "traffic": put(ahead, .traffic, &later)
        case "shut", "all": put(ahead, .landslide, &later)
        default: break
        }
        return Plan(town: t, from: a, to: b, goal: goal, first: first, later: later, when: r.uniform(5, 12), condition: Condition.named(kind == "night" || kind == "all" ? "night" : "clear"), seed: base + i)
    }
    static func drive(_ p: Plan, _ d: SeqModel?, _ c: SeqModel?, careless: Bool = false) -> TripRun {
        let run = TripRun(town: p.town, from: p.from, to: p.to, goal: p.goal, events: p.first, condition: p.condition, driver: d, chooser: c, careless: careless, seed: p.seed)
        while run.end == nil { if run.clock >= p.when { run.setEvents(p.later) }; run.step() }
        return run
    }
    public struct Tally: Sendable { public var arrived = 0, clean = 0, crashes = 0, turnedBack = 0, reroutes = 0, missedTolls = 0, seconds: Float = 0, metres: Float = 0
        mutating func add(_ r: TripRun) {
            arrived += r.arrived ? 1 : 0; clean += r.clean ? 1 : 0; crashes += r.car.crashes; turnedBack += r.turnedBack; reroutes += r.reroutes; missedTolls += r.missedTolls
            if r.clean { seconds += r.clock; metres += r.car.distance }
        }
    }
    /// The teacher's time and distance on every trip: the 100% mark.
    private static let par: [String: [(clock: Float, metres: Float)]] = Dictionary(uniqueKeysWithValues: kinds.map { k in
        nonisolated(unsafe) var v = [(clock: Float, metres: Float)](repeating: (0, 0), count: trips); let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: trips) { i in
            let r = drive(plan(k.id, i, base: 8000), nil, nil); lock.lock(); v[i] = (r.clock, r.car.distance); lock.unlock()
        }
        return (k.id, v)
    })
    /// Scores one network's driving and route choice together. A trip scores 0 unless it ends without a crash.
    public static func report(_ f: Family, driver: SeqModel, chooser: SeqModel?) -> (report: FamilyReport, tally: Tally) {
        var out = FamilyReport(family: f), sum = Tally(); out.fits = true
        for k in kinds { for i in 0..<trips {
            let p = plan(k.id, i, base: 8000), r = drive(p, driver, chooser), best = par[k.id]![i]
            sum.add(r)
            let s = !r.clean ? 0 : p.goal == .time ? best.clock / r.clock : best.metres / max(1, r.car.distance)
            out.samples[k.id, default: []].append(100 * Double(min(1.1, s)))
        } }
        return (out, sum)
    }
    /// Percent of practice trips finished without a crash, for choosing settings. The towns appear in no test.
    static func practice(_ driver: SeqModel) -> Double {
        var t = Tally(); for k in kinds { for i in 0..<trips { t.add(drive(plan(k.id, i, base: 8500), driver, nil)) } }
        return 100 * Double(t.clean) / Double(kinds.count * trips)
    }
    /// How the teacher, or a careless driver, gets on. For the self-check.
    public static func teacher(_ kind: String, careless: Bool = false) -> Tally {
        var t = Tally(); for i in 0..<trips { t.add(drive(plan(kind, i, base: 8000), nil, nil, careless: careless)) }; return t
    }
}

/// Training drives across towns that are not used in any test.
enum TripSchool {
    static func collect(_ data: inout SeqData, seeds: Range<Int>, policy: SeqModel?) {
        let weather = Condition.all.filter { !$0.unseen && $0.obstacles == 0 }
        for s in seeds {
            var r = RNG(s &* 53 &+ 9)
            let t = Town(seed: 1000 + s % 1000), c = r.chance(0.4) ? weather[0] : r.pick(weather), a = r.int(t.places.count), b = (a + 1 + r.int(t.places.count - 1)) % t.places.count
            var e: RoadEvents = [:]
            for q in t.roads where r.chance(0.55) { e[q.id, default: []].insert(r.pick([.traffic, .ice, .toll, .car, .person, .crates, .closure])) }
            // The teacher picks the route. Now and then it is a poor one, to practise stopping and turning back.
            let run = TripRun(town: t, from: a, to: b, goal: .time, events: e, condition: c, driver: policy, chooser: nil, careless: false, seed: s)
            run.said.lane = r.chance(0.85) ? 1 : 0
            let wobble: Float = policy == nil ? r.uniform(0, 0.3) : 0.05, surprise = r.uniform(4, 25)
            var x: [Float] = [], y: [Float] = [], parts: [([Float], [Float])] = [], sprung = false
            while run.end == nil, run.clock < 60 {
                if !sprung, run.clock > surprise, let road = run.road { sprung = true; var n = e; n[road, default: []].insert(r.pick([.closure, .landslide, .traffic, .ice])); run.setEvents(n) }
                run.step(wobble: wobble) { sx, sy, new in
                    if new, !x.isEmpty { parts.append((x, y)); x = []; y = [] }
                    x += sx; y += sy
                }
            }
            for (px, py) in parts + [(x, y)] { data.append(x: px, y: py) }
        }
    }
}
