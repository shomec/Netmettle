import Foundation
import simd

/// The road tests. `straight` is used for training and typed commands but is not scored.
public enum RoadTest: String, CaseIterable, Identifiable, Sendable {
    case parked, pedestrian, left, right, closed, red, yellow, green, straight
    public var id: String { rawValue }
    public static let scored: [RoadTest] = [.parked, .pedestrian, .left, .right, .closed, .red, .yellow, .green]
    private var info: (String, String, String) {
        switch self {
        case .parked: return ("Parked car", "car.side.fill", "Steer around a car parked in the lane, without touching it or the kerb")
        case .pedestrian: return ("Person crossing", "figure.walk", "Someone steps out ahead. Let them cross, then carry on")
        case .left: return ("Turn left", "arrow.turn.up.left", "Told to turn left at the junction")
        case .right: return ("Turn right", "arrow.turn.up.right", "Told to turn right at the junction")
        case .closed: return ("Road closed", "arrow.triangle.branch", "The road ahead is closed. Follow the diversion sign left or right")
        case .red: return ("Red light", "xmark.octagon.fill", "Stop before the line, then go when it turns green")
        case .yellow: return ("Yellow light", "exclamationmark.triangle.fill", "The light turns yellow on approach. Slow down, and never cross on red")
        case .green: return ("Green light", "checkmark.circle.fill", "Go through without stopping")
        case .straight: return ("Straight on", "arrow.up", "Carry on through the junction")
        }
    }
    public var title: String { info.0 }
    public var symbol: String { info.1 }
    public var detail: String { info.2 }
}

public enum RoadResult: String, CaseIterable, Sendable {
    case passed = "Passed", hitCar = "Hit the parked car", hitPerson = "Hit the person", hitCrates = "Hit the crates", leftRoad = "Left the road", hitBarrier = "Hit the barrier"
    case ranRed = "Crossed on red", noSlowing = "Did not slow for yellow", stoppedOnGreen = "Stopped at a green light", wrongWay = "Went the wrong way", tooSlow = "Got stuck"
}

public enum Signal: Int, Sendable { case none, red, yellow, green }

/// Everything random about one attempt. The same seed gives every network the same attempt.
public struct RoadTrial: Sendable {
    public let test: RoadTest, seed: Int
    /// What the driver is told: -1 left, 0 straight on, 1 right.
    public var instruction: Float = 0
    /// Diversion arrow when the road ahead is closed.
    public var diversion: Float = 0
    public var signal: Signal = .green
    var startX: Float, startZ: Float
    var signalHold: Float, yellowAt: Float
    public var parked: V2?
    public var crossingX: Float?, personSide: Float, personSpeed: Float, personTrigger: Float
    /// The direction the car should leave the junction.
    public var target: Float { test == .closed ? diversion : instruction }

    /// `mixed` varies the direction in tests that are not about direction, for richer training.
    public init(_ t: RoadTest, seed: Int, mixed: Bool = false) {
        var r = RNG(seed &* 101 &+ 17)
        test = t; self.seed = seed
        startX = r.uniform(-78, -64); startZ = Junction.lane + r.uniform(-0.4, 0.4)
        signalHold = r.uniform(3, 6); yellowAt = r.uniform(20, 32)
        personSide = r.chance(0.5) ? 1 : -1; personSpeed = personSide > 0 ? r.uniform(1.1, 1.9) : r.uniform(2.2, 3)
        // Step out so that a car that does not react arrives as the person reaches its lane.
        personTrigger = min(33, 9 * (6.3 - personSide * Junction.lane) / personSpeed * r.uniform(0.85, 1.05) + 1)
        let spot = r.uniform(-44, -26), wobble = r.uniform(-0.4, 0.4), side: Float = r.chance(0.5) ? 1 : -1, way = Float(r.int(3) - 1)
        switch t {
        case .parked: parked = V2(spot, Junction.lane + wobble)
        case .pedestrian: crossingX = spot
        case .left: instruction = -1
        case .right: instruction = 1
        case .closed: diversion = side
        case .red: signal = .red
        default: break
        }
        if mixed, t != .left, t != .right, t != .closed, t != .straight { instruction = way }
        if mixed, t != .red, t != .yellow, t != .green, r.chance(0.3) { signal = .none }
    }
}

/// Two crossing roads with rounded corners. The car arrives from -x and keeps right.
public enum Junction {
    public static let half: Float = 5, corner: Float = 9, lane: Float = 2.4
    public static let stopLine: Float = -10, barrierX: Float = 13, reach: Float = 95, exit: Float = 32

    /// Distance from the kerb, negative when off the road.
    static func clearance(_ p: V2) -> Float {
        let a = simd_abs(p)
        if a.x <= corner, a.y <= corner { return simd_length(V2(corner, corner) - a) - (corner - half) }
        return max(a.y > corner ? half - a.x : -.infinity, a.x > corner ? half - a.y : -.infinity)
    }
    /// Kerb lines as short segments.
    public static let kerbs: [(V2, V2)] = {
        var out: [(V2, V2)] = []
        for sx: Float in [-1, 1] { for sz: Float in [-1, 1] {
            var line = [V2(reach, half)]
            for i in 0...6 { let a = Float(i) / 6 * .pi / 2; line.append(V2(corner - sin(a) * 4, corner - cos(a) * 4)) }
            line.append(V2(half, reach))
            for i in 1..<line.count { out.append((line[i-1] * V2(sx, sz), line[i] * V2(sx, sz))) }
        } }
        return out
    }()
    /// Lane-centre route for each direction, every half metre.
    static func route(_ way: Float) -> [V2] {
        var p: [V2] = []
        func line(_ a: V2, _ b: V2) { let n = Int(simd_distance(a, b) * 2); for i in 0..<n { p.append(simd_mix(a, b, V2(repeating: Float(i) / Float(n)))) } }
        if way == 0 { line(V2(-reach, lane), V2(reach, lane)); return p }
        let r: Float = way > 0 ? 6.5 : 9.5, end = V2(-way * lane, way > 0 ? lane + r : lane - r), from = V2(end.x - r, lane)
        line(V2(-reach, lane), from)
        let n = Int(r * .pi / 2 * 2)
        for i in 0..<n { let a = Float(i) / Float(n) * .pi / 2; p.append(from + V2(sin(a) * r, way * (1 - cos(a)) * r)) }
        line(end, V2(end.x, way * reach))
        return p
    }
    static let routes: [Float: [V2]] = [-1: route(-1), 0: route(0), 1: route(1)]
}

/// One car making one attempt.
public final class RoadRun {
    public static let features = Car.beams.count + 15
    public static let timeLimit: Float = 40
    public let trial: RoadTrial
    public private(set) var body = Chassis(), time: Float = 0, signal: Signal
    public private(set) var person: V2?, personWalking = false
    public private(set) var result: RoadResult?
    public private(set) var exitWay: Float?
    public private(set) var beamsSeen = [Float?](repeating: nil, count: Car.beams.count)
    /// A hazard dropped into this attempt.
    public private(set) var hazard: Hazard?
    private var rng: RNG, clock: Float = 0, entered = false, passed = false, crossed = false
    private var yellowSpeed: Float = 0, yellowMin: Float = 99, rolling = false, at = 0

    public init(_ t: RoadTrial) {
        trial = t; signal = t.signal; rng = RNG(t.seed &* 7 &+ 3)
        body.pos = V2(t.startX, t.startZ)
        if let x = t.crossingX { person = V2(x, t.personSide * 6.3) }
    }
    private var toLine: Float { Junction.stopLine - (body.pos.x + 2) }

    /// Range beams, own motion, satnav, and noisy detections of lights, people and signs.
    public func sense() -> [Float] {
        var out = [Float](); out.reserveCapacity(RoadRun.features)
        let p = body.pos
        var walls = Junction.kerbs
        if trial.test == .closed { walls.append((V2(Junction.barrierX, -5), V2(Junction.barrierX, 5))) }
        var round: [(ang: Float, dist: Float, r: Float)] = []
        func see(_ q: V2, _ r: Float) {
            let e = q - p; var a = atan2(e.y, e.x) - body.yaw; a = atan2(sin(a), cos(a)); round.append((a, simd_length(e), r))
        }
        if let c = trial.parked { for o: Float in [-1.4, 0, 1.4] { see(c + V2(o, 0), 1) } }
        if let q = person { see(q, 0.35) }
        if let z = hazard, z.active {
            if z.kind == .car { for o: Float in [-1.4, 0, 1.4] { see(z.pos + z.dir * o, 1) } } else { see(z.pos, z.kind.radius) }
        }
        for (k, b) in Car.beams.enumerated() {
            var d: Float = 1000
            let r = V2(cos(body.yaw + b), sin(body.yaw + b))
            for (s, t) in walls {
                let a = s - p, e = t - s, den = r.x * e.y - r.y * e.x
                if abs(den) < 1e-6 { continue }
                let l = (a.x * e.y - a.y * e.x) / den, u = (a.x * r.y - a.y * r.x) / den
                if l > 0, l < d, u >= 0, u <= 1 { d = l }
            }
            let half = min(k > 0 ? b - Car.beams[k-1] : 9, k < Car.beams.count - 1 ? Car.beams[k+1] - b : 9) / 2
            for o in round where abs(o.ang - b) < half + asin(min(1, o.r / max(o.dist, 1.2))) { d = min(d, max(0, o.dist - o.r)) }
            d *= 1 + rng.normal() * 0.015
            beamsSeen[k] = d < 40 ? d : nil
            out.append(d < 40 ? 1 - d / 40 : 0)
        }
        let near = passed ? 0 : max(0, min(1, 1 + p.x / 45))
        out += [body.speed / 10, body.yawRate, near > 0 ? trial.instruction : 0, near]
        // The camera misses the light in 8% of frames and mistakes its colour in 2%.
        var lamp: [Float] = [0, 0, 0, 0, 0]
        if signal != .none, !crossed, toLine < 45, !rng.chance(0.08) {
            let c = rng.chance(0.02) ? 1 + rng.int(3) : signal.rawValue
            lamp[c - 1] = 1; lamp[3] = max(0, 1 - max(0, toLine) / 45 * (1 + rng.normal() * 0.03))
            // Close up, the camera measures the line more finely.
            lamp[4] = max(0, 1 - max(0, toLine) / 9 * (1 + rng.normal() * 0.03))
        }
        out += lamp
        var who: [Float] = [0, 0, 0, 0]
        var seen = person
        if let z = hazard, z.walking, person == nil || simd_distance(z.pos, p) < simd_distance(person!, p) { seen = z.pos }
        if let q = seen, !rng.chance(0.1) {
            let e = q - p, f = simd_dot(e, body.heading), l = simd_dot(e, Track.right(body.heading))
            if f > -1, f < 35 { who = [1, 1 - f / 35 + rng.normal() * 0.01, l / 7 + rng.normal() * 0.03, max(0, 1 - f / 12)] }
        }
        out += who
        let sign = trial.test == .closed && near > 0 && !rng.chance(0.08)
        out += [sign ? near : 0, sign ? trial.diversion : 0]
        return out
    }

    /// The training teacher. It sees the true state, which the networks never do.
    /// `careless` ignores lights, people, obstacles, signs and instructions: the control that shows each test bites.
    public func teacher(careless: Bool = false) -> Action {
        let way = careless ? 0 : trial.target, route = Junction.routes[way]!, p = body.pos
        while at + 1 < route.count, simd_distance_squared(route[at+1], p) < simd_distance_squared(route[at], p) { at += 1 }
        var v: Float = 9
        if way != 0 {
            // Reach 4.8 m/s by the start of the bend and hold it until the car is straight again.
            let bend = route.firstIndex { abs($0.y - Junction.lane) > 0.02 }!, end = bend + (way > 0 ? 20 : 29)
            if at < end { v = min(v, (4.8 * 4.8 + 2 * 2.2 * max(0, Float(bend - at) / 2)).squareRoot()) }
        }
        func stop(_ d: Float) { v = min(v, d < 0.3 ? 0 : (2 * 2.8 * d).squareRoot()) }
        if !careless, !crossed, toLine < 45 {
            if signal == .red { stop(toLine - 1.2) }
            if signal == .yellow { v = min(v, 5); if toLine > 3 { stop(toLine - 1.2) } }
        }
        if !careless, let q = person, q.x > p.x - 1 {
            let ahead = q.x - p.x - 2, to = -trial.personSide
            // Still in, or heading into, the strip the car needs.
            if !personWalking, abs(q.y) > 6, q.y * trial.personSide > 0 { v = min(v, ahead < 26 ? 6 : 9) }
            else if (q.y - p.y) * to < 2.3 { stop(ahead - 3) }
        }
        let look = 3.2 + 0.5 * body.speed
        var goal = route[min(route.count - 1, at + Int(look * 2))]
        if !careless, let c = trial.parked, goal.x > c.x - 8.5, goal.x < c.x + 5 { goal.y = min(goal.y, c.y - 3.1) }
        if let c = trial.parked, p.x > c.x - 22, p.x < c.x + 4 { v = min(v, 6) }
        if !careless, let z = hazard, z.active {
            let f = simd_dot(z.pos - p, z.dir), n = Track.right(z.dir)
            if z.kind == .person {
                if f > 0, f < 40, simd_dot(z.pos - p, n) * -z.side < 2.3 { stop(f - 5) }
            } else if f < 24, f > -4 {
                v = min(v, 6)
                let g = simd_dot(goal - z.pos, z.dir), l = simd_dot(goal - z.pos, n)
                if g > -8.5, g < 5, l > -3.1 { goal -= n * (l + 3.1) }
            }
        }
        let e = goal - p
        var a = atan2(e.y, e.x) - body.yaw; a = atan2(sin(a), cos(a))
        return Action(steer: atan(2 * Car.wheelbase * sin(a) / max(2, simd_length(e))) / Car.maxSteer,
                      throttle: v <= 0 ? min(-Car.brakeHold, -body.speed * 0.5) : (v - body.speed) * 0.5)
    }

    /// Puts a hazard on the car's route. Returns false when there is no clear stretch of road left for one.
    public func drop(_ k: HazardKind, id: Int) -> Bool {
        guard result == nil, body.speed > 5, hazard?.active != true else { return false }
        let route = Junction.routes[trial.target]!, p = body.pos
        let here = route.indices.min { simd_distance_squared(route[$0], p) < simd_distance_squared(route[$1], p) }!
        let far = HazardKind.distance(k, speed: body.speed, cruise: 9, grip: 1)
        var i = here + Int(far * 2)
        // Keep clear of the scenario's own parked car or crossing, and of the junction itself.
        for x in [trial.parked?.x, trial.crossingX].compactMap({ $0 }) where i < route.count && route[i].y == Junction.lane && abs(route[i].x - x) < 14 && p.x < x + 14 { i += Int((x + 15 - route[i].x) * 2) }
        while i < route.count, route[i].x > -17, max(abs(route[i].x), abs(route[i].y)) < 21 { i += 1 }
        guard i < route.count - 2, route[i].x < 0 && abs(route[i].y) < 5 || max(abs(route[i].x), abs(route[i].y)) < 25 else { return false }
        var r = RNG(id &* 71 &+ 5)
        let d = simd_normalize(route[i + 1] - route[i]), n = Track.right(d), side: Float = r.chance(0.5) ? 1 : -1
        // Lane centres sit 2.4 m right of the road's centre line.
        let across = 6.3 - side * Junction.lane, reach = Float(i - here) / 2 / max(body.speed, min(9, body.speed + 2))
        let at = k == .person ? route[i] + n * (side * 6.3 - Junction.lane) : route[i]
        hazard = Hazard(kind: k, id: id, pos: at, dir: d, side: side, pace: min(4.5, across / max(0.8, reach)))
        return true
    }
    /// Moves the hazard, watches the car's reaction and returns the result of any contact.
    private func meetHazard() -> RoadResult? {
        guard var z = hazard else { return nil }
        defer { hazard = z }
        z.age += Car.dt
        guard z.active else { z.sinceOutcome += Car.dt; return nil }
        let n = Track.right(z.dir)
        if z.kind == .person, simd_dot(body.pos - z.pos, n) * -z.side > -20, z.age * z.pace < 12.6 { z.pos -= n * (z.side * z.pace * Car.dt) }
        z.slowest = min(z.slowest, body.speed)
        let parts: [Float] = z.kind == .car ? [-1.4, 0, 1.4] : [0]
        var gap: Float = 99
        for o: Float in [-1.3, 0, 1.3] { for q in parts { gap = min(gap, simd_distance(body.pos + body.heading * o, z.pos + z.dir * q)) } }
        gap -= z.kind == .car ? 1.85 : z.kind == .person ? 1.2 : 1.75
        z.closest = min(z.closest, gap)
        if gap < 0 { z.finish(.hit); return z.kind == .car ? .hitCar : z.kind == .person ? .hitPerson : .hitCrates }
        if simd_dot(body.pos - z.pos, z.dir) > 4, abs(simd_dot(body.pos - z.pos, n)) < 9 { z.finish(.handled) }
        return nil
    }

    public func advance(_ a: Action) {
        guard result == nil else { return }
        move(a)
        // Only failures the hazard could have caused count against it.
        if let r = result { switch r {
        case .leftRoad, .hitBarrier, .hitCar, .hitPerson: hazard?.finish(.crashed)
        case .tooSlow: hazard?.finish(.stuck)
        default: break
        } }
    }
    private func move(_ a: Action) {
        let dt = Car.dt
        time += dt
        body.turn(a, grip: 1, dt: dt); body.move(dt: dt)
        let p = body.pos, h = body.heading
        updateSignal(dt)
        if var q = person {
            if !personWalking, q.x - p.x < trial.personTrigger, abs(q.y) > 6, q.y * trial.personSide > 0 { personWalking = true }
            if personWalking { q.y -= trial.personSide * trial.personSpeed * dt; if q.y * trial.personSide < -6.3 { personWalking = false } }
            person = q
        }
        if let r = meetHazard() { result = r; return }
        for o: Float in [-1.3, 0, 1.3] {
            let c = p + h * o
            if let k = trial.parked, [-1.4, 0, 1.4].contains(where: { simd_distance(c, k + V2($0, 0)) < 1.85 }) { result = .hitCar; return }
            if let q = person, simd_distance(c, q) < 1.2 { result = .hitPerson; return }
            if trial.test == .closed, c.x + 0.8 > Junction.barrierX, abs(c.y) < 6 { result = .hitBarrier; return }
        }
        if Junction.clearance(p) < 0.6 { result = .leftRoad; return }
        if !crossed, toLine < 0 {
            crossed = true
            if signal == .red { result = .ranRed; return }
            if trial.test == .yellow, signal == .yellow, yellowMin > 0.65 * yellowSpeed { result = .noSlowing; return }
        }
        if body.speed > 4 { rolling = true }
        if trial.test == .green, rolling, !crossed, body.speed < 1.5 { result = .stoppedOnGreen; return }
        let box = simd_abs(p)
        if max(box.x, box.y) < Junction.corner { entered = true } else if entered { passed = true }
        if passed, max(box.x, box.y) > Junction.exit {
            let way: Float = box.y > box.x ? (p.y > 0 ? 1 : -1) : (p.x > 0 ? 0 : 9)
            exitWay = way; result = way == trial.target ? .passed : .wrongWay; return
        }
        if time > RoadRun.timeLimit + (hazard == nil ? 0 : 15) { result = .tooSlow }
    }
    private func updateSignal(_ dt: Float) {
        switch (trial.test, signal) {
        case (.red, .red): if toLine < 20 { clock += dt }; if clock > trial.signalHold { signal = .green }
        case (.yellow, .green) where clock == 0 && !crossed && toLine < trial.yellowAt: signal = .yellow; yellowSpeed = body.speed
        case (.yellow, .yellow):
            clock += dt; if !crossed { yellowMin = min(yellowMin, body.speed) }
            if clock > 3 {
                signal = .red
                if !crossed, yellowMin > 0.65 * yellowSpeed { result = .noSlowing }
            }
        case (.yellow, .red): clock += dt; if clock > 3 + trial.signalHold { signal = .green }
        default: break
        }
    }

    /// Runs to the end. `policy` nil means the teacher drives; `record` gets each reading with the teacher's answer.
    static func finish(_ t: RoadTrial, policy: Streamer?, careless: Bool = false, wobble: Float = 0, surprise: Bool = false, record: (([Float], [Float]) -> Void)? = nil) -> RoadRun {
        let run = RoadRun(t)
        var rng = RNG(t.seed &+ 9), act = Action(steer: 0, throttle: 0), drift: Float = 0, i = 0
        var luck = RNG(t.seed &+ 31), hazards = 0
        policy?.reset()
        while run.result == nil {
            if i % Car.controlEvery == 0 {
                if surprise, run.hazard?.active != true, luck.chance(HazardSchool.chance),
                   run.drop(luck.pick(HazardKind.allCases), id: HazardSchool.firstID + t.seed * 10 + hazards) { hazards += 1 }
                let x = run.sense()
                let right = record != nil || policy == nil ? run.teacher(careless: careless) : nil
                if let record, let r = right { record(x, [r.steer, r.throttle]) }
                if let policy { let o = policy.push(x); act = Action(steer: o[0], throttle: o[1]) } else { act = right! }
                if wobble > 0 { drift = 0.85 * drift + rng.normal() * wobble * 0.5; act = Action(steer: act.steer + drift, throttle: act.throttle) }
            }
            run.advance(act); i += 1
        }
        return run
    }
}

public enum RoadSchool {
    static let T = 16, trials = 40
    static let shape = TaskShape(input: .dense(features: RoadRun.features), T: T, outputs: 2, readout: .regression)

    static func collect(_ data: inout SeqData, seeds: Range<Int>, policy: Streamer?) {
        let extra = Int(Float(seeds.count) * HazardSchool.share)
        for s in Array(seeds) + (0..<extra).map({ 200_000 + seeds.lowerBound + $0 }) {
            let t = RoadTrial(RoadTest.allCases[s % RoadTest.allCases.count], seed: s, mixed: true)
            var x: [Float] = [], y: [Float] = []
            _ = RoadRun.finish(t, policy: policy, wobble: policy == nil ? Float(s % 4) * 0.08 : 0, surprise: s >= 200_000) { x += $0; y += $1 }
            data.append(x: x, y: y)
        }
    }
    /// The 40 fixed attempts at one test. nil tests the teacher.
    public static func attempt(_ t: RoadTest, _ m: SeqModel?, careless: Bool = false, from: Int = 700_000) -> [RoadResult] {
        let st = m.map(Streamer.init)
        return (0..<trials).map { RoadRun.finish(RoadTrial(t, seed: from + $0), policy: st, careless: careless).result! }
    }
}
