import Foundation
import simd

public typealias V2 = SIMD2<Float>

/// A driving condition. Everything that changes what the car feels or senses is here.
public struct Condition: Identifiable, Sendable {
    public let id: String, title: String, symbol: String, detail: String
    public var grip: Float = 1            // 1 = dry asphalt
    public var range: Float = 40          // metres the range sensor can see
    public var noise: Float = 0.01        // relative range noise
    public var dropout: Float = 0         // chance that one beam returns nothing
    public var gust: Float = 0            // peak side-wind push, m/s
    public var blackout: Float = 0        // chance per second that all beams go dark
    public var obstacles = 0
    public var night = false, rain = false, snow = false
    /// Never shown during training, to test generalisation.
    public var unseen = false

    public static let all: [Condition] = [
        .init(id: "clear", title: "Clear day", symbol: "sun.max.fill", detail: "Dry road, full sensor range"),
        .init(id: "rain", title: "Heavy rain", symbol: "cloud.heavyrain.fill", detail: "Less grip, noisy beams that drop out", grip: 0.65, range: 30, noise: 0.06, dropout: 0.15, rain: true),
        .init(id: "fog", title: "Dense fog", symbol: "cloud.fog.fill", detail: "Sensors see only 13 m ahead", range: 13, noise: 0.03),
        .init(id: "ice", title: "Snow and ice", symbol: "snowflake", detail: "A third of normal grip, slow steering response", grip: 0.36, range: 32, noise: 0.03, snow: true),
        .init(id: "night", title: "Night", symbol: "moon.stars.fill", detail: "Sensors see 20 m, more noise", range: 20, noise: 0.04, night: true),
        .init(id: "wind", title: "Gusty wind", symbol: "wind", detail: "Side gusts push the car across the road", gust: 2.4),
        .init(id: "blackout", title: "Sensor blackouts", symbol: "eye.slash.fill", detail: "All beams go dark for up to 1.4 s", blackout: 0.35),
        .init(id: "traffic", title: "Traffic", symbol: "car.2.fill", detail: "Slow vehicles and parked obstacles to steer around", obstacles: 11),
        .init(id: "storm", title: "Night storm", symbol: "cloud.bolt.rain.fill", detail: "Rain, wind, dark and blackouts together. Never seen in training", grip: 0.6, range: 20, noise: 0.06, dropout: 0.12, gust: 1.6, blackout: 0.2, night: true, rain: true, unseen: true),
    ]
    public static func named(_ id: String) -> Condition { all.first { $0.id == id } ?? all[0] }
}

/// A road centre line at even spacing: a closed circuit, or an open path across town.
/// Lateral offsets and curvature are positive to the right.
public final class Track {
    public let pts: [V2], dir: [V2], curvature: [Float]
    public let ds: Float, length: Float, closed: Bool
    public static let halfWidth: Float = 5
    public var count: Int { pts.count }

    /// An open path through the given points, about a metre apart.
    init(path raw: [V2]) {
        var cum: [Float] = [0]
        for i in 1..<raw.count { cum.append(cum[i-1] + simd_distance(raw[i-1], raw[i])) }
        let L = cum.last!, n = Int(L / 1.5), step = L / Float(n)
        var j = 0
        let p = (0...n).map { i -> V2 in
            let s = min(L, Float(i) * step)
            while j < raw.count - 2, cum[j+1] < s { j += 1 }
            return simd_mix(raw[j], raw[j+1], V2(repeating: min(1, (s - cum[j]) / max(1e-5, cum[j+1] - cum[j]))))
        }
        func at(_ i: Int) -> Int { max(0, min(n, i)) }
        let d = (0...n).map { simd_normalize(p[at($0 + 1)] - p[at($0 - 1)]) }
        pts = p; dir = d; ds = step; length = L; closed = false
        curvature = (0...n).map { i in
            let a = d[at(i - 2)], b = d[at(i + 2)]
            return atan2(a.x*b.y - a.y*b.x, simd_dot(a, b)) / (4 * step)
        }
    }
    /// A circuit built from a randomly perturbed circle.
    public init(seed: Int) {
        var rng = RNG(seed &* 7919 &+ 13)
        while true {
            let R = rng.uniform(75, 105)
            let waves = (2...6).map { k in (Float(k), rng.uniform(0.02, 0.34) / Float(k).squareRoot(), rng.uniform(0, 2 * .pi)) }
            let flip: Float = rng.chance(0.5) ? 1 : -1
            let raw: [V2] = (0..<2400).map { i in
                let a = Float(i) / 2400 * 2 * .pi
                let r = R * (1 + waves.reduce(0) { $0 + $1.1 * cos($1.0 * a + $1.2) })
                return V2(r * cos(a), flip * r * sin(a))
            }
            var cum: [Float] = [0]
            for i in 1...raw.count { cum.append(cum[i-1] + simd_distance(raw[i-1], raw[i % raw.count])) }
            let L = cum.last!, n = Int(L / 1.5), step = L / Float(n)
            var p: [V2] = [], j = 0
            for i in 0..<n {
                let s = Float(i) * step
                while cum[j+1] < s { j += 1 }
                p.append(simd_mix(raw[j], raw[(j+1) % raw.count], V2(repeating: (s - cum[j]) / max(1e-5, cum[j+1] - cum[j]))))
            }
            let d = (0..<n).map { simd_normalize(p[($0+1) % n] - p[($0+n-1) % n]) }
            let k = (0..<n).map { i -> Float in
                let a = d[(i+n-2) % n], b = d[(i+2) % n]
                return atan2(a.x*b.y - a.y*b.x, simd_dot(a, b)) / (4 * step)
            }
            // Reject bends too tight for the road width, and roads that pinch together.
            guard k.allSatisfy({ abs($0) < 1 / 13 }), raw.allSatisfy({ simd_length($0) > 22 }) else { continue }
            pts = p; dir = d; curvature = k; ds = step; length = L; closed = true
            return
        }
    }
    @inline(__always) public func wrap(_ i: Int) -> Int { if !closed { return max(0, min(count - 1, i)) }; let m = i % count; return m < 0 ? m + count : m }
    @inline(__always) public static func right(_ d: V2) -> V2 { V2(-d.y, d.x) }

    public func point(s: Float, lateral: Float) -> (p: V2, yaw: Float) {
        var u = s / ds
        if closed { u = u.truncatingRemainder(dividingBy: Float(count)); if u < 0 { u += Float(count) } } else { u = max(0, min(Float(count) - 1.01, u)) }
        let i = Int(u) % count, f = u - floor(u), k = (i + 1) % count
        let d = simd_normalize(simd_mix(dir[i], dir[k], V2(repeating: f)))
        return (simd_mix(pts[i], pts[k], V2(repeating: f)) + Track.right(d) * lateral, atan2(d.y, d.x))
    }
    /// Nearest road position, searching around a previous index.
    public func project(_ p: V2, near: Int) -> (index: Int, s: Float, lateral: Float) {
        var best = near, bd = Float.infinity
        for o in -8...8 { let i = wrap(near + o), q = simd_distance_squared(p, pts[i]); if q < bd { bd = q; best = i } }
        let e = p - pts[best]
        return (best, Float(best) * ds + simd_dot(e, dir[best]), simd_dot(e, Track.right(dir[best])))
    }
    /// Signed distance along the road from a to b, in -L/2...L/2.
    public func gap(_ a: Float, _ b: Float) -> Float {
        if !closed { return b - a }
        var g = (b - a).truncatingRemainder(dividingBy: length)
        if g > length / 2 { g -= length }; if g < -length / 2 { g += length }
        return g
    }
}

public struct Obstacle: Sendable { public var s0: Float, lateral: Float, speed: Float; public static let radius: Float = 1.1 }

/// What the driver has been asked to do. Set by voice commands.
public struct Goal: Equatable, Sendable {
    public var lane: Float = 0      // -1 left, 0 centre, 1 right
    public var speed: Float = 1     // share of the cruising speed
    public init(lane: Float = 0, speed: Float = 1) { self.lane = lane; self.speed = speed }
}

public final class World {
    public let track: Track
    public internal(set) var obstacles: [Obstacle]
    public var condition: Condition
    public private(set) var time: Float = 0
    public init(trackSeed: Int, condition: Condition) {
        let road = Track(seed: trackSeed)
        track = road; self.condition = condition
        var rng = RNG(trackSeed &+ 555)
        let n = condition.obstacles
        // One shared speed per road (parked, or a slow convoy), so two obstacles never meet and block it.
        let pace: Float = rng.chance(0.5) ? 0 : 2
        obstacles = (0..<n).map { i in
            Obstacle(s0: 35 + (road.length - 45) * Float(i) / Float(max(1, n)) + rng.uniform(-6, 6),
                     lateral: rng.uniform(1, 2.7) * (rng.chance(0.5) ? 1 : -1), speed: pace)
        }
    }
    /// One car's route across town. It starts empty.
    init(track: Track, condition: Condition, time: Float = 0) { self.track = track; self.condition = condition; self.time = time; obstacles = [] }
    public func tick(_ dt: Float) { time += dt }
    public func obstacleS(_ o: Obstacle) -> Float { o.s0 + o.speed * time }
}

public struct Action: Sendable { public var steer: Float, throttle: Float
    public init(steer: Float, throttle: Float) { self.steer = max(-1, min(1, steer)); self.throttle = max(-1, min(1, throttle)) }
}

/// Bicycle-model motion with limited grip, shared by the open road and the junction course.
public struct Chassis: Sendable {
    public var pos = V2(), yaw: Float = 0, speed: Float = 0, yawRate: Float = 0, wheel: Float = 0
    public init() {}
    public var heading: V2 { V2(cos(yaw), sin(yaw)) }

    mutating func turn(_ a: Action, grip: Float, dt: Float) {
        wheel += (a.steer * Car.maxSteer - wheel) * min(1, dt / 0.1)
        speed = max(0, min(Car.topSpeed * 1.15, speed + a.throttle * (a.throttle > 0 ? 4 : 7) * max(0.45, grip) * dt))
        // Tyres cannot supply more than grip × 9 m/s² sideways: beyond that the car runs wide.
        let limit = 9 * grip / max(speed, 1)
        let want = max(-limit, min(limit, speed * tan(wheel) / Car.wheelbase))
        yawRate += (want - yawRate) * min(1, dt / (0.08 + 0.3 * (1 - grip)))
        yaw += yawRate * dt
    }
    mutating func move(push: V2 = V2(), dt: Float) { pos += (heading * speed + push) * dt }
}

/// The robot car: bicycle model with limited grip, a range sensor and a crash rule.
public final class Car {
    public static let beams: [Float] = [-90, -50, -25, -12, -5, 0, 5, 12, 25, 50, 90].map { $0 * .pi / 180 }
    public static let features = beams.count + 10
    public static let topSpeed: Float = 15, wheelbase: Float = 2.6, maxSteer: Float = 0.55
    public static let penalty: Float = 3, dt: Float = 1 / 60, controlEvery = 6, brakeHold: Float = 0.3

    public private(set) var body = Chassis()
    public var pos: V2 { body.pos }
    public var yaw: Float { body.yaw }
    public var speed: Float { body.speed }
    public var yawRate: Float { body.yawRate }
    public private(set) var index = 0, s: Float = 0, lateral: Float = 0
    /// Metres of road covered while driving. Recovery time after a crash earns nothing.
    public private(set) var distance: Float = 0
    public private(set) var crashes = 0, hold: Float = 0
    public private(set) var laneErrorSum: Float = 0, laneSamples = 0
    /// Last sensed beam lengths in metres, for display. nil = nothing returned.
    public private(set) var beamsSeen = [Float?](repeating: nil, count: Car.beams.count)
    public var dark: Bool { darkFor > 0 }
    public var goal = Goal()
    /// A hazard dropped in front of this car. Other cars do not meet it.
    public private(set) var hazard: Hazard?
    /// A turn in the road, drawn as a three-point turn: from one pose to another. Every car makes the same one.
    private var turning: (from: Chassis, to: Chassis, left: Float)?
    public var turningRound: Bool { turning != nil }
    static let turnTime: Float = 5
    private var rng: RNG, darkFor: Float = 0, gust: Float = 0, gustTarget: Float = 0

    public init(world: World, seed: Int, s: Float = 0, lateral: Float = 0, hold: Float = 2) {
        rng = RNG(seed &* 31 &+ 7)
        place(world, s: s, lateral: lateral); self.hold = hold
    }
    private func locate(_ w: World) {
        let tr = w.track, near = tr.pts.indices.min { simd_distance_squared(tr.pts[$0], pos) < simd_distance_squared(tr.pts[$1], pos) }!
        let q = tr.project(pos, near: near)
        index = q.index; s = q.s; lateral = q.lateral
    }
    /// Carries on from here along a new route that shares the road the car is on.
    func follow(_ w: World) {
        let old = s; locate(w)
        if hazard != nil { hazard!.s += s - old }
    }
    /// Turns to face the other way, onto a route that leads back.
    func turnRound(_ w: World) {
        let from = body; hazard = nil
        locate(w)
        let q = w.track.point(s: s, lateral: 2.4)
        var to = Chassis(); to.pos = q.p; to.yaw = q.yaw
        // The short way round, turning left.
        while to.yaw > from.yaw { to.yaw -= 2 * .pi }; while to.yaw < from.yaw - 2 * .pi { to.yaw += 2 * .pi }
        lateral = 2.4; turning = (from, to, Car.turnTime)
    }
    /// Counts running into a barrier.
    func hitBarrier() { crashes += 1; hold = Car.penalty; body.speed = 0 }
    private func place(_ w: World, s: Float, lateral l: Float) {
        let q = w.track.point(s: s, lateral: l)
        body = Chassis(); body.pos = q.p; body.yaw = q.yaw
        index = w.track.wrap(Int(s / w.track.ds)); self.s = s; lateral = l
    }

    /// Reads the noisy sensors into the network's input vector.
    public func sense(_ w: World) -> [Float] {
        let c = w.condition, tr = w.track
        if darkFor <= 0, c.blackout > 0, rng.chance(c.blackout * 0.1) { darkFor = rng.uniform(0.5, 1.4) }
        darkFor -= 0.1
        var out = [Float](); out.reserveCapacity(Car.features)
        let near = Int(42 / tr.ds)
        // Road edges within sensor reach, as two polylines.
        var edges: [(V2, V2)] = []; edges.reserveCapacity(near * 3)
        for side: Float in [-Track.halfWidth, Track.halfWidth] {
            var prev: V2?
            for o in stride(from: -8, through: near, by: 1) {
                let i = tr.wrap(index + o), p = tr.pts[i] + Track.right(tr.dir[i]) * side - pos
                if let q = prev { edges.append((q, p)) }
                prev = p
            }
        }
        var ahead: [(ang: Float, dist: Float, r: Float)] = w.obstacles.compactMap { o in
            let os = w.obstacleS(o)
            guard abs(tr.gap(s, os)) < 45 else { return nil }
            let e = tr.point(s: os, lateral: o.lateral).p - pos
            var a = atan2(e.y, e.x) - yaw
            a = atan2(sin(a), cos(a))
            return (a, simd_length(e), Obstacle.radius)
        }
        if let z = hazard, z.active {
            let e = z.pos - pos, a = atan2(e.y, e.x) - yaw
            if simd_length(e) < 45 { ahead.append((atan2(sin(a), cos(a)), simd_length(e), z.kind.radius)) }
        }
        for (k, b) in Car.beams.enumerated() {
            var d: Float = 1000
            let r = V2(cos(yaw + b), sin(yaw + b))
            for (p, q) in edges {
                let e = q - p, den = r.x * e.y - r.y * e.x
                if abs(den) < 1e-6 { continue }
                let t = (p.x * e.y - p.y * e.x) / den, u = (p.x * r.y - p.y * r.x) / den
                if t > 0, t < d, u >= 0, u <= 1 { d = t }
            }
            // Beams are cones that reach half way to their neighbours, so obstacles cannot hide between them.
            let half = min(k > 0 ? b - Car.beams[k-1] : 9, k < Car.beams.count - 1 ? Car.beams[k+1] - b : 9) / 2
            for o in ahead where abs(o.ang - b) < half + asin(min(1, o.r / max(o.dist, 1.2))) { d = min(d, max(0, o.dist - o.r)) }
            d *= 1 + rng.normal() * c.noise
            let seen = darkFor <= 0 && d < c.range && !(c.dropout > 0 && rng.chance(c.dropout))
            beamsSeen[k] = seen ? max(0, d) : nil
            out.append(seen ? 1 - max(0, d) / 40 : 0)
        }
        out += [speed / 10, yawRate, c.grip + rng.normal() * 0.12, goal.lane, goal.speed]
        // The camera places the nearest object against the lane markings, which the beams cannot do on a
        // bend, and tells people from things. It misses 10% of frames, more in rain, and sees as far as the beams.
        var found: [(gap: Float, lateral: Float, person: Bool)] = w.obstacles.map { (tr.gap(s, w.obstacleS($0)), $0.lateral, false) }
        if let z = hazard, z.active { found.append((tr.gap(s, z.s), z.lateral, z.kind == .person)) }
        var thing: [Float] = [0, 0, 0, 0, 0]
        if let o = found.filter({ $0.gap > -2 && $0.gap < min(c.range, 35) }).min(by: { $0.gap < $1.gap }), darkFor <= 0, !rng.chance(0.1 + c.dropout) {
            thing = [1, 1 - o.gap / 35 + rng.normal() * 0.01, o.lateral / 7 + rng.normal() * 0.03, max(0, 1 - o.gap / 12), o.person ? 1 : 0]
        }
        out += thing
        return out
    }

    /// The training teacher. It sees the true state, which the networks never do.
    public func teacher(_ w: World, careless: Bool = false) -> Action {
        let tr = w.track, c = w.condition
        var lane = goal.lane * 2.4, v = Car.topSpeed * goal.speed
        v = min(v, c.range / 1.7)
        for o in stride(from: 0, to: Int(40 / tr.ds), by: 2) {
            let k = abs(tr.curvature[tr.wrap(index + o)])
            v = min(v, (4.6 * c.grip / max(k, 0.004) + 2 * 2.2 * c.grip * Float(o) * tr.ds).squareRoot())
        }
        var best: (Float, Obstacle)?
        for o in w.obstacles {
            let g = tr.gap(s, w.obstacleS(o))
            if g > -4, g < 26, g < best?.0 ?? 99 { best = (g, o) }
        }
        if !careless, let z = hazard, z.active {
            let g = tr.gap(s, z.s)
            if z.kind == .person {
                // Wait until they are clear of the strip the car needs.
                if g > 0, (z.lateral - lateral) * -z.side < 2.2 { v = min(v, g < 5.5 ? 0 : (2 * 4.5 * max(0.45, c.grip) * (g - 5)).squareRoot()) }
            } else if g > -4, g < best?.0 ?? 99 { best = (g, Obstacle(s0: z.s, lateral: z.lateral, speed: 0)) }
        }
        if let (_, o) = best {
            v = min(v, 9)
            if abs(lane - o.lateral) < 3.3 { lane = o.lateral > 0 ? min(lane, o.lateral - 3.4) : max(lane, o.lateral + 3.4) }
        }
        let look = 4.5 + 0.55 * speed
        let e = tr.point(s: s + look, lateral: lane).p - pos
        var a = atan2(e.y, e.x) - yaw
        a = atan2(sin(a), cos(a))
        let steer = atan(2 * Car.wheelbase * sin(a) / max(2, simd_length(e)))
        // Once told to stop, hold the brake. Zero throttle would let the smallest error roll the car forward.
        return Action(steer: steer / Car.maxSteer, throttle: v <= 0 ? min(-Car.brakeHold, -speed * 0.45) : (v - speed) * 0.45)
    }

    /// Advances physics by `dt`. Returns true if the car crashed on this step.
    @discardableResult
    public func advance(_ w: World, _ a: Action) -> Bool {
        let dt = Car.dt, tr = w.track, c = w.condition
        if let z = hazard, !z.active { hazard!.sinceOutcome += dt; if z.sinceOutcome > 3 { hazard = nil } }
        if hold > 0 { hold -= dt; return false }
        if var t = turning {
            t.left -= dt
            let u = max(0, min(1, 1 - t.left / Car.turnTime)), k = u * u * (3 - 2 * u)
            body.pos = simd_mix(t.from.pos, t.to.pos, V2(repeating: k)); body.yaw = t.from.yaw + (t.to.yaw - t.from.yaw) * k
            body.speed = 0; body.yawRate = 0; body.wheel = -Car.maxSteer * sin(.pi * u)
            turning = t.left > 0 ? t : nil
            if turning == nil { body = t.to; locate(w) }
            return false
        }
        body.turn(a, grip: c.grip, dt: dt)
        if rng.chance(dt / 1.2) { gustTarget = rng.uniform(-c.gust, c.gust) }
        gust += (gustTarget - gust) * dt / 0.3
        let push = speed > 1 ? Track.right(tr.dir[index]) * gust : V2()
        body.move(push: push, dt: dt)
        let q = tr.project(pos, near: index)
        distance += max(-1, min(1, tr.gap(s, q.s)))
        index = q.index; s = q.s; lateral = q.lateral
        laneErrorSum += abs(lateral - goal.lane * 2.4); laneSamples += 1
        let hit = w.obstacles.first { abs(tr.gap(s, w.obstacleS($0))) < Obstacle.radius + 1.3 && abs($0.lateral - lateral) < Obstacle.radius + 0.8 }
        let struck = meetHazard(w)
        guard abs(lateral) > Track.halfWidth - 0.5 || hit != nil || struck else { return false }
        hazard?.finish(struck ? .hit : .crashed)
        crashes += 1
        place(w, s: s + (hit == nil && !struck ? 0 : 9), lateral: 0)
        hold = Car.penalty
        return true
    }
    /// Puts a hazard in this car's path. Returns false if the car is not under way or is still dealing with one.
    public func drop(_ k: HazardKind, _ w: World, id: Int, before limit: Float = .infinity) -> Bool {
        guard hold <= 0, speed > 5, hazard?.active != true else { return false }
        var r = RNG(id &* 71 &+ 5), at = s + HazardKind.distance(k, speed: speed, cruise: Car.topSpeed * goal.speed, grip: w.condition.grip)
        // Never beside existing traffic, which could block the whole road.
        for _ in 0..<4 { for o in w.obstacles where abs(w.track.gap(at, w.obstacleS(o))) < 13 { at = w.obstacleS(o) + 14 } }
        guard at < limit else { return false }
        let side: Float = r.chance(0.5) ? 1 : -1, reach = w.track.gap(s, at) / (speed + 1)
        // Off centre, so there is always room to pass on one side.
        let lean = abs(lateral) > 0.4 ? (lateral > 0 ? Float(1) : -1) : side
        let l = k == .person ? side * 6 : lean * max(1, min(2.7, abs(lateral)))
        var z = Hazard(kind: k, id: id, pos: V2(), dir: V2(1, 0), side: side, pace: min(4.5, (6 - side * lateral) / max(0.8, reach)))
        z.s = at; z.lateral = l
        hazard = z; settle(w)
        return true
    }
    private func settle(_ w: World) {
        guard let z = hazard else { return }
        let q = w.track.point(s: z.s, lateral: z.lateral)
        hazard!.pos = q.p; hazard!.dir = V2(cos(q.yaw), sin(q.yaw))
    }
    /// Moves the hazard, watches the car's reaction and returns true on contact.
    private func meetHazard(_ w: World) -> Bool {
        guard var z = hazard, z.active else { return false }
        // A car told to stop is not stuck.
        if goal.speed > 0 { z.age += Car.dt }
        if z.kind == .person, abs(z.lateral) < 6.5 { z.lateral -= z.side * z.pace * Car.dt }
        let g = w.track.gap(s, z.s), dl = abs(z.lateral - lateral), long = z.kind.radius + 1.3, wide = z.kind.radius + 0.8
        z.slowest = min(z.slowest, speed)
        z.closest = min(z.closest, simd_length(V2(max(0, abs(g) - long), max(0, dl - wide))))
        let hit = abs(g) < long && dl < wide
        if !hit { if g < -4 { z.finish(.handled) } else if z.age > 15 { z.finish(.stuck) } }
        hazard = z; settle(w)
        return hit
    }
    public var laneError: Float { laneSamples == 0 ? 0 : laneErrorSum / Float(laneSamples) }
}
