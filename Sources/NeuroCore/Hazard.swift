import Foundation
import simd

/// Something that suddenly blocks the road while a car is driving.
public enum HazardKind: String, CaseIterable, Identifiable, Sendable {
    case car, person, crates
    public var id: String { rawValue }
    public var title: String { self == .car ? "Broken-down car" : self == .person ? "Person running out" : "Fallen crates" }
    public var symbol: String { self == .car ? "car.side.fill" : self == .person ? "figure.run" : "shippingbox.fill" }
    var noun: String { self == .car ? "car" : self == .person ? "person" : "crates" }
    var radius: Float { self == .car ? 1.1 : self == .person ? 0.35 : 0.9 }

    /// How far ahead it appears: reaction time, plus the distance this car needs to stop, plus a margin.
    /// `cruise` is the speed the car is heading for, so one that is still pulling away gets fair warning.
    static func distance(_ k: HazardKind, speed: Float, cruise: Float, grip: Float) -> Float {
        let v = max(speed, min(cruise, speed + 4))
        return 0.6 * v + v * v / (2 * 7 * max(0.45, grip)) + (k == .crates ? 4 : 7)
    }
}

public enum HazardOutcome: CaseIterable, Sendable {
    case handled, hit, crashed, stuck
    public var title: String { self == .handled ? "Avoided" : self == .hit ? "Hit the hazard" : self == .crashed ? "Crashed avoiding it" : "Stuck behind it" }
}

/// How a run of hazards ended for one network.
public struct HazardStats: Equatable, Sendable {
    public private(set) var ends: [HazardKind: [HazardOutcome: Int]] = [:]
    private var gaps: Float = 0, speeds: Float = 0
    public init() {}
    public mutating func add(_ k: HazardKind, _ o: HazardOutcome) { ends[k, default: [:]][o, default: 0] += 1 }
    public mutating func add(_ z: Hazard, _ o: HazardOutcome) { add(z.kind, o); if o == .handled { gaps += max(0, z.closest); speeds += z.slowest } }
    /// nil counts every kind.
    public func faced(_ k: HazardKind? = nil) -> Int { HazardOutcome.allCases.reduce(0) { $0 + count($1, k) } }
    public func count(_ o: HazardOutcome, _ k: HazardKind? = nil) -> Int { ends.filter { k == nil || $0.key == k }.reduce(0) { $0 + ($1.value[o] ?? 0) } }
    /// Average narrowest gap in metres and lowest speed in mph, over hazards avoided.
    public var averageGap: Double? { let n = count(.handled); return n == 0 ? nil : Double(gaps) / Double(n) }
    public var averageSlowest: Double? { let n = count(.handled); return n == 0 ? nil : Double(speeds) * 2.23694 / Double(n) }
}

/// One hazard, as one car meets it.
public struct Hazard: Sendable {
    public let kind: HazardKind, id: Int
    /// Position on the ground and the direction of the road there.
    public internal(set) var pos: V2, dir: V2
    /// Which kerb a person starts from, 1 for the right.
    public let side: Float
    let pace: Float
    var s: Float = 0, lateral: Float = 0
    public internal(set) var age: Float = 0, sinceOutcome: Float = 0
    public internal(set) var outcome: HazardOutcome?
    /// How the car reacted: its lowest speed and the narrowest gap between the two.
    public internal(set) var slowest: Float = 99, closest: Float = 99
    public var active: Bool { outcome == nil }
    public var walking: Bool { kind == .person && active }

    public var summary: String {
        switch outcome {
        case nil: return "Reacting to the \(kind.noun)"
        case .hit: return "Hit the \(kind.noun)"
        case .crashed: return "Crashed avoiding the \(kind.noun)"
        case .stuck: return "Stuck behind the \(kind.noun)"
        case .handled: return "Avoided the \(kind.noun) by \(String(format: "%.1f", max(0, closest))) m, slowest \(Int(slowest * 2.23694)) mph"
        }
    }
    mutating func finish(_ o: HazardOutcome) { if outcome == nil { outcome = o } }
}

/// Surprise hazards on training drives. Every network meets the same number, on roads, attempts
/// and hazards that are used in no test.
enum HazardSchool {
    /// Extra drives with hazards, as a share of the ordinary ones, which all stay.
    static let share: Float = 0.5
    static let firstID = 1_000_000
    /// Chance per reading of dropping one while driving: about one every five seconds.
    static let chance: Float = 0.02
}

/// Repeated hazards without a display, to measure how each network copes. nil tests the teacher.
public enum HazardTrial {
    /// The same fixed hazards for every network on one task: about 60 of each kind.
    /// `practice` swaps in different roads, attempts and hazards, for choosing settings.
    public static func stats(_ t: TaskKind, _ m: SeqModel?, practice: Bool = false) -> HazardStats {
        var s = HazardStats()
        for k in HazardKind.allCases { for o in t == .drive ? drive(k, m, practice: practice) : road(k, m, practice: practice) { s.add(k, o) } }
        return s
    }
    public static func drive(_ k: HazardKind, _ m: SeqModel?, careless: Bool = false, practice: Bool = false) -> [HazardOutcome] {
        var out: [HazardOutcome] = []
        for (j, c) in [Condition.all[0], Condition.all[1], Condition.all[4]].enumerated() {
            for road in 0..<5 {
                let w = World(trackSeed: (practice ? 7500 : 7000) + road, condition: c), car = Car(world: w, seed: road), st = m.map(Streamer.init)
                var act = Action(steer: 0, throttle: 0), n = 0, next: Float = road % 2 == 0 ? 0 : 7
                for i in 0..<Int(90 / Car.dt) where n < 4 {
                    if i % Car.controlEvery == 0 {
                        let x = car.sense(w)
                        if let st { let o = st.push(x); act = Action(steer: o[0], throttle: o[1]) } else { act = car.teacher(w, careless: careless) }
                    }
                    if w.time > next, car.hazard == nil, car.drop(k, w, id: (practice ? 5000 : 0) + j * 100 + road * 10 + n) { next = .infinity }
                    let before = car.hazard?.outcome
                    if car.advance(w, act) { st?.reset() }
                    if before == nil, let o = car.hazard?.outcome { out.append(o); n += 1; next = w.time + 7 }
                    w.tick(Car.dt)
                }
            }
        }
        return out
    }
    public static func road(_ k: HazardKind, _ m: SeqModel?, careless: Bool = false, practice: Bool = false) -> [HazardOutcome] {
        let st = m.map(Streamer.init)
        return (0..<60).compactMap { i in
            let run = RoadRun(RoadTrial([RoadTest.straight, .left, .right][i % 3], seed: (practice ? 900_000 : 800_000) + i))
            var act = Action(steer: 0, throttle: 0), n = 0, r = RNG(i + (practice ? 7040 : 40))
            let at = r.uniform(0, 8)
            st?.reset()
            while run.result == nil {
                if n % Car.controlEvery == 0 {
                    let x = run.sense()
                    if let st { let o = st.push(x); act = Action(steer: o[0], throttle: o[1]) } else { act = run.teacher(careless: careless) }
                }
                if run.time > at, run.hazard == nil { _ = run.drop(k, id: i + (practice ? 7000 : 0)) }
                run.advance(act); n += 1
            }
            return run.hazard?.outcome
        }
    }
}
