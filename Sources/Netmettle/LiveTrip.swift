import SwiftUI
import SceneKit
import NeuroCore

/// What the interface shows about one car.
struct TripState: Identifiable {
    var family: Family?            // nil = teacher
    var clock: Float = 0, distance: Float = 0, remaining: Float = 0, speed: Float = 0, crashes = 0, tolls = 0, missedTolls = 0, reroutes = 0, turnedBack = 0
    var started = false, dark = false, recovering = false, turning = false, end: TripEnd?
    var pos = V2(), route: [Leg] = [], first: [Leg] = []
    var note: String?, heard: String?, hazard = HazardStatus()
    var id: String { family?.rawValue ?? "teacher" }
    var clean: Bool { end == .arrived && crashes == 0 }
}
struct RouteOption: Identifiable { let id: Int, legs: [Leg], metres: Float }
struct TripTally { var trips = 0, clean = 0, wins = 0 }

enum CameraMode: String, CaseIterable, Identifiable { case chase = "Chase", onboard = "On board", overhead = "Overhead"; var id: String { rawValue } }

func miles(_ m: Float) -> String { String(format: "%.2f mi", m / 1609.34) }
func minutes(_ s: Float) -> String { let t = Int(s.rounded()); return "\(t / 60):\(String(format: "%02d", t % 60))" }

/// The live trip across town. Simulation runs on SceneKit's render thread; the interface reads snapshots.
final class LiveTrip: NSObject, ObservableObject, SCNSceneRendererDelegate, @unchecked Sendable {
    private final class Racer {
        let family: Family?, run: TripRun, node: CarNode, hazard = HazardView()
        var heard: String?
        init(_ f: Family?, _ r: TripRun) { family = f; run = r; node = CarNode(family: f) }
    }
    /// The town on screen. No network has trained or been tested in it.
    static let town = Town(seed: 2021)
    static let weathers = Condition.all.filter { $0.obstacles == 0 }

    // Interface side
    @Published var states: [TripState] = []
    @Published private(set) var from = 1
    @Published private(set) var to = 13
    @Published private(set) var goal = TripGoal.time
    @Published private(set) var weather = Condition.all[0]
    @Published private(set) var events: RoadEvents = [:]
    @Published private(set) var options: [RouteOption] = []
    @Published private(set) var running = false
    @Published private(set) var tally: [Family: TripTally] = [:]
    /// Why the last request could not be carried out.
    @Published var notice: String?
    @Published var follow: Family = .gru { didSet { locked { self.followNow = self.follow } } }
    @Published var camera: CameraMode = .chase { didSet { locked { self.cameraNow = self.camera; self.snap = true } } }
    @Published var beams = true { didSet { locked { self.beamsNow = self.beams } } }
    @Published var paused = false { didSet { locked { self.pausedNow = self.paused } } }

    let scene = SCNScene(), cameraNode = SCNNode()
    private let lock = NSRecursiveLock()
    private var stage: Stage?, pendingStage: Stage?, racers: [Racer] = [], retired: [Racer] = []
    private var networks: [Family: (drive: SeqModel, route: SeqModel?)] = [:], drivers: [Family: SeqModel] = [:], choosers: [Family: SeqModel] = [:], listeners: [Family: SeqModel] = [:]
    private var followNow: Family = .gru, cameraNow: CameraMode = .chase, beamsNow = true, pausedNow = false, snap = true, go = false, counted = false
    private var logs: [Family?: HazardLog] = [:], hazards = 0, seed = 40
    private var last: TimeInterval = 0, debt: Float = 0, lastPublish: TimeInterval = 0
    private var eventsNow: RoadEvents = [:], propsStale = true, ends = (0, 0), pinsStale = true, painted: ObjectIdentifier?
    private var eye = SIMD3<Float>(), look = SIMD3<Float>()

    override init() {
        super.init()
        let c = SCNCamera(); c.zFar = 1300; c.zNear = 0.15; c.fieldOfView = 58; c.wantsHDR = true; c.bloomIntensity = 0.35; c.bloomThreshold = 0.9
        c.wantsExposureAdaptation = false
        cameraNode.camera = c
        scene.rootNode.addChildNode(cameraNode)
        pendingStage = Stage(town: Self.town, condition: weather)
        prepare(start: true)
    }
    private func locked(_ f: () -> Void) { lock.lock(); f(); lock.unlock() }
    private var town: Town { Self.town }

    // MARK: Networks

    func setNetworks(_ t: TaskKind, _ o: [Family: Outcome]) {
        let m = o.compactMapValues { $0.models["all"] }
        if t == .drive { drivers = m; choosers = [:] } else { choosers = m }
        // Wait for both halves: a car needs to steer and to choose its way.
        guard t == .route else { return }
        locked {
            networks = Dictionary(uniqueKeysWithValues: drivers.map { ($0, ($1, choosers[$0])) }); logs = [:]
        }
        tally = [:]
        if networks[follow] == nil, let f = Family.allCases.first(where: { networks[$0] != nil }) { follow = f }
        prepare(start: true)
    }
    func setListeners(_ o: [Family: Outcome]) { locked { listeners = o.compactMapValues { $0.models["all"] } } }
    var canListen: Bool { !listeners.isEmpty }

    // MARK: Planning

    func setTrip(from a: Int? = nil, to b: Int? = nil, goal g: TripGoal? = nil) {
        let a = a ?? from, b = b ?? to
        guard a != b else { notice = "Choose two different places."; return }
        guard town.connected(a, b, events: events) else { notice = "No open road joins \(town.places[a].name) and \(town.places[b].name). Reopen a road first."; return }
        from = a; to = b; goal = g ?? goal; notice = nil
        prepare(start: false)
    }
    func swapEnds() { let a = from; from = to; to = a; prepare(start: false) }
    func start() { prepare(start: true) }

    /// Puts every car at A. The render thread swaps the cars in: touching the live scene from here
    /// while SceneKit holds its own lock would deadlock.
    private func prepare(start: Bool) {
        lock.lock(); let nets = networks; seed += 1; let n = seed; lock.unlock()
        let fams: [Family?] = nets.isEmpty ? [nil] : Family.allCases.filter { nets[$0] != nil }
        // The same map and sensor noise for all. Cars leave three seconds apart, and each has its own clock.
        let next = fams.enumerated().map { i, f in
            Racer(f, TripRun(town: town, from: from, to: to, goal: goal, events: events, condition: weather, driver: f.flatMap { nets[$0]?.drive }, chooser: f.flatMap { nets[$0]?.route }, seed: n, delay: Float(i) * 3))
        }
        options = town.options(from: from, to: to, events: events).enumerated().map { RouteOption(id: $0, legs: $1, metres: town.length($1)) }
        let e = events, places = (from, to)
        locked {
            retired += racers; racers = next; debt = 0; snap = true; go = start; counted = false; painted = nil
            eventsNow = e; propsStale = true; ends = places; pinsStale = true
        }
        running = start
        publish()
    }
    func setWeather(_ c: Condition) {
        weather = c
        let s = Stage(town: town, condition: c)
        locked { pendingStage = s; for r in racers { r.run.base = c } }
    }

    // MARK: Events

    func has(_ e: RoadEvent, _ road: Int) -> Bool { events[road]?.contains(e) ?? false }
    func toggle(_ e: RoadEvent, _ road: Int) {
        var n = events
        if has(e, road) { n[road]!.remove(e); if n[road]!.isEmpty { n[road] = nil } }
        else {
            n[road, default: []].insert(e)
            if e.blocks, !stillOpen(n) { notice = "That would leave no way through to \(town.places[to].name)."; return }
        }
        notice = nil; apply(n)
    }
    func clearEvents() { notice = nil; apply([:]) }
    private func apply(_ n: RoadEvents) {
        events = n
        locked { eventsNow = n; propsStale = true; for r in racers { r.run.setEvents(n) } }
        if !running { prepare(start: false) }
    }
    private func stillOpen(_ e: RoadEvents) -> Bool { town.connected(from, to, events: e) }

    /// One click: sudden hazards appear in front of every car, and everything else on the road ahead of the followed car.
    func ahead(_ e: RoadEvent) {
        notice = nil
        if let k = e.sudden { drop(k); return }
        lock.lock()
        let lead = racers.first { $0.family == followNow && $0.run.end == nil } ?? racers.first { $0.run.end == nil }
        let r = lead?.run, legs = r?.legs ?? [], at = r?.at ?? 0
        // Far enough ahead that the car still has a junction at which to change its mind.
        let near = r.map { r in legs.indices.filter { $0 > at && r.starts[$0] - r.car.s > 75 } } ?? []
        lock.unlock()
        for i in near + legs.indices.filter({ $0 > at && !near.contains($0) }) where !has(e, legs[i].road) {
            var n = events; n[legs[i].road, default: []].insert(e)
            if !e.blocks || stillOpen(n) { apply(n); return }
        }
        notice = legs.isEmpty || at == legs.count - 1 ? "No junctions left on this trip. Start a trip, or click a road on the map." : "No road ahead can take that. Click a road on the map."
    }
    func surprise() { ahead(RoadEvent.allCases.randomElement()!) }
    func drop(_ k: HazardKind) {
        guard running else { notice = "Start the trip first."; return }
        locked { hazards += 1; for r in racers where r.run.end == nil { logs[r.family, default: HazardLog()].queued = (k, hazards) } }
        publish()
    }

    /// Every car hears the same words through its own language network.
    func say(_ text: String) {
        locked {
            for r in racers {
                guard let f = r.family else { continue }
                guard let m = listeners[f] else { r.heard = "No language network fits"; continue }
                let p = Language.classify(text, m), k = p.firstIndex(of: p.max()!)!
                let intent = Intent(rawValue: k)!
                r.heard = "\(intent.title) · \(Int((p[k] * 100).rounded()))%"
                r.run.said = intent.apply(r.run.said)
            }
        }
        publish()
    }

    // MARK: Render thread

    func renderer(_ renderer: any SCNSceneRenderer, updateAtTime t: TimeInterval) {
        lock.lock()
        let dt = last == 0 ? 0 : Float(min(0.1, t - last)); last = t
        if !pausedNow { debt += dt; while debt >= Car.dt { step(); debt -= Car.dt } }
        dress()
        place(dt)
        lock.unlock()
        if t - lastPublish > 0.12 { lastPublish = t; publish() }
    }
    /// Advances the trip without a display, for the snapshot tool.
    func fastForward(_ seconds: Float) { locked { for _ in 0..<Int(seconds / Car.dt) { step() }; snap = true }; publish() }

    private func step() {
        guard go else { return }
        for r in racers where r.run.end == nil {
            var log = logs[r.family] ?? HazardLog()
            // Waits for a car that is stopped, recovering, still busy with the last one or near a junction it must stop for.
            if let q = log.queued, r.run.started, r.run.drop(q.kind, id: q.id) { log.queued = nil }
            r.run.step()
            log.count(r.run.car.hazard)
            if r.run.end != nil { log.queued = nil }
            logs[r.family] = log
        }
        if !counted, racers.allSatisfy({ $0.run.end != nil }) {
            counted = true
            let clean = racers.filter { $0.run.clean }.sorted { TripRank.better($0.run, $1.run) }, done = racers.compactMap { r in r.family.map { ($0, r.run.clean) } }, best = clean.first?.family
            DispatchQueue.main.async {
                for (f, ok) in done { var t = self.tally[f] ?? TripTally(); t.trips += 1; if ok { t.clean += 1 }; if f == best { t.wins += 1 }; self.tally[f] = t }
                self.running = false
            }
        }
    }
    /// Brings the scene up to date with what the interface asked for.
    private func dress() {
        if let next = pendingStage {
            pendingStage = nil
            for r in racers { r.node.removeFromParentNode(); r.hazard.clear() }
            stage?.tearDown(); scene.removeAllParticleSystems()
            stage = next; scene.rootNode.addChildNode(next.root); next.light(scene, cameraNode)
            propsStale = true; pinsStale = true; painted = nil
        }
        guard let stage else { return }
        for r in retired { r.node.removeFromParentNode(); r.hazard.clear() }; retired = []
        for r in racers where r.node.parent == nil { stage.root.addChildNode(r.node) }
        if propsStale { propsStale = false; stage.show(eventsNow) }
        if pinsStale { pinsStale = false; stage.mark(from: ends.0, to: ends.1) }
    }

    private func place(_ dt: Float) {
        guard let stage, let lead = racers.first(where: { $0.family == followNow }) ?? racers.first else { return }
        let night = lead.run.base.night, moving = !pausedNow && go
        for r in racers {
            let c = r.run.car, done = r.run.end != nil
            // Only the followed car lights the road, or the cars behind would blind the view.
            r.node.update(c.body, dt: moving && !done ? dt : 0, holding: c.hold > 0 || done, faded: c.hold > 0 && c.crashes > 0, headlights: night && r === lead)
            r.node.isHidden = r !== lead && (!r.run.started || done)
            r.hazard.update(c.hazard, in: stage.root, family: r.family, mine: r === lead)
            r.node.showBeams(beamsNow && r === lead && cameraNow != .onboard && !done, c.beamsSeen)
            r.node.nameTag?.isHidden = r === lead ? cameraNow == .onboard : simd_distance(r.node.simdPosition, eye) < 9
        }
        stage.moveTraffic(lead.run.world)
        if painted != ObjectIdentifier(lead.run.world) {
            painted = ObjectIdentifier(lead.run.world)
            stage.showRoute(lead.run.world.track, from: lead.run.car.s, to: lead.run.starts.last ?? 0, lead.family?.paint ?? .white)
        }
        let c = lead.run.car, p = SIMD3(c.pos.x, 0, c.pos.y), d = SIMD3(cos(c.yaw), 0, sin(c.yaw))
        let wantEye: SIMD3<Float>, wantLook: SIMD3<Float>
        switch cameraNow {
        case .chase: wantEye = p - d * 10.5 + SIMD3(0, 4.6, 0); wantLook = p + d * 7 + SIMD3(0, 0.6, 0)
        case .onboard: wantEye = p + d * 0.35 + SIMD3(0, 2.05, 0); wantLook = p + d * 14 + SIMD3(0, 0.7, 0)
        case .overhead: wantEye = p + SIMD3(0, 95, 40); wantLook = p
        }
        let k = snap || cameraNow == .onboard ? 1 : 1 - exp(-dt * 4.5)
        eye += (wantEye - eye) * k; look += (wantLook - look) * (snap ? 1 : min(1, k * 1.6)); snap = false
        cameraNode.simdPosition = eye
        cameraNode.simdLook(at: look, up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
        cameraNode.camera?.fieldOfView = cameraNow == .overhead ? 46 : cameraNow == .onboard ? 70 : 58
        stage.follow(p)
    }

    private func publish() {
        lock.lock()
        let s = racers.sorted { TripRank.better($0.run, $1.run) }.map { r -> TripState in
            let c = r.run.car, q = r.run
            return TripState(family: r.family, clock: q.clock, distance: c.distance, remaining: q.remaining, speed: c.speed, crashes: c.crashes, tolls: q.tolls, missedTolls: q.missedTolls, reroutes: q.reroutes, turnedBack: q.turnedBack,
                             started: q.started, dark: c.dark, recovering: c.hold > 0 && c.crashes > 0, turning: c.turningRound, end: q.end, pos: c.pos,
                             route: q.legs.isEmpty ? [] : Array(q.legs[q.at...]), first: q.firstRoute, note: q.note, heard: r.heard, hazard: (logs[r.family] ?? HazardLog()).status(c.hazard))
        }
        lock.unlock()
        DispatchQueue.main.async { self.states = s }
    }
}
