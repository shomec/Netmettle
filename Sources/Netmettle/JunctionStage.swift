import SceneKit
import NeuroCore

private func rgb(_ r: Double, _ g: Double, _ b: Double) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }

/// The junction, its traffic light and whatever the current attempt puts in the way.
final class JunctionStage {
    let root = SCNNode()
    private let props = SCNNode()
    fileprivate let sun = SCNNode(), light = SCNNode()
    fileprivate var lamps: [SCNMaterial] = [], person: SCNNode?, legs: [SCNNode] = []

    init(_ scene: SCNScene) {
        let ground = SCNPlane(width: 700, height: 700), gm = material(.white, rough: 1)
        gm.diffuse.contents = Stage.speckle((0.27, 0.35, 0.19), spread: 0.09); gm.diffuse.wrapS = .repeat; gm.diffuse.wrapT = .repeat
        gm.diffuse.contentsTransform = SCNMatrix4MakeScale(60, 60, 1); gm.diffuse.mipFilter = .linear; ground.materials = [gm]
        root.addChildNode(light)
        let gn = SCNNode(geometry: ground); gn.simdEulerAngles.x = -.pi / 2; gn.simdPosition.y = -0.08; root.addChildNode(gn)

        let tar = material(rgb(0.17, 0.175, 0.185), rough: 0.92), path = material(rgb(0.52, 0.51, 0.49), rough: 1), line = material(rgb(0.92, 0.92, 0.88), rough: 0.6)
        let L = Junction.reach * 2
        slab(0, 0, L, 15, -0.05, path); slab(0, 0, 15, L, -0.055, path); slab(0, 0, 24, 24, -0.045, path)
        slab(0, 0, L, 10, 0, tar); slab(0, 0, 10, L, -0.004, tar)
        for sx: Float in [-1, 1] { for sz: Float in [-1, 1] { corner(sx, sz, tar) } }
        for s: Float in [-1, 1] {
            let mid = (Junction.corner + Junction.reach) / 2, len = Junction.reach - Junction.corner
            for z: Float in [-4.75, 4.75] { slab(s * mid, z, len, 0.16, 0.012, line); slab(z, s * mid, 0.16, len, 0.012, line) }
            for i in 0..<14 { let d = s * (13 + Float(i) * 6); slab(d, 0, 3, 0.14, 0.012, line); slab(0, d, 0.14, 3, 0.012, line) }
        }
        slab(Junction.stopLine, 2.4, 0.45, 4.7, 0.014, line)
        slab(-Junction.stopLine, -2.4, 0.45, 4.7, 0.014, line); slab(-2.4, Junction.stopLine, 4.7, 0.45, 0.014, line); slab(2.4, -Junction.stopLine, 4.7, 0.45, 0.014, line)
        town(); trafficLight()
        root.addChildNode(props)

        let sky = Stage.sky((0.16, 0.38, 0.72), (0.74, 0.85, 0.93), stars: false)
        scene.background.contents = sky; scene.lightingEnvironment.contents = sky; scene.lightingEnvironment.intensity = 1.1
        scene.fogColor = rgb(0.74, 0.85, 0.93); scene.fogStartDistance = 90; scene.fogEndDistance = 330
        let l = SCNLight(); l.type = .directional; l.color = rgb(1, 0.96, 0.88); l.intensity = 1050; l.castsShadow = true; l.shadowMode = .deferred
        l.shadowMapSize = CGSize(width: 1536, height: 1536); l.shadowSampleCount = 6; l.shadowRadius = 3; l.shadowColor = NSColor(white: 0, alpha: 0.55)
        l.orthographicScale = 42; l.zFar = 220; l.zNear = 1; l.automaticallyAdjustsShadowProjection = false
        sun.light = l; root.addChildNode(sun)
        scene.rootNode.addChildNode(root)
    }

    private func slab(_ x: Float, _ z: Float, _ w: Float, _ l: Float, _ y: Float, _ m: SCNMaterial, to parent: SCNNode? = nil) {
        let p = SCNPlane(width: CGFloat(w), height: CGFloat(l)); p.materials = [m]
        let n = SCNNode(geometry: p); n.simdEulerAngles.x = -.pi / 2; n.simdPosition = SIMD3(x, y, z); n.castsShadow = false; (parent ?? root).addChildNode(n)
    }
    /// Fills the space between the square crossing and the rounded kerb.
    private func corner(_ sx: Float, _ sz: Float, _ m: SCNMaterial) {
        var v = [SCNVector3(sx * 4.9, -0.002, sz * 4.9)], idx: [Int32] = []
        for i in 0...10 { let a = Float(i) / 10 * .pi / 2; v.append(SCNVector3(sx * (9 - sin(a) * 4), -0.002, sz * (9 - cos(a) * 4))) }
        for i in 1...10 { idx += sx * sz > 0 ? [0, Int32(i), Int32(i + 1)] : [0, Int32(i + 1), Int32(i)] }
        // Both windings, so the patch is lit whichever way the corner faces.
        idx += stride(from: 0, to: idx.count, by: 3).flatMap { [idx[$0], idx[$0+2], idx[$0+1]] }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: v), SCNGeometrySource(normals: v.map { _ in SCNVector3(0, 1, 0) })], elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        g.materials = [m]; let n = SCNNode(geometry: g); n.castsShadow = false; root.addChildNode(n)
    }
    private func town() {
        var r = RNG(12)
        for sx: Float in [-1, 1] { for sz: Float in [-1, 1] { for i in 0..<4 { for side in 0..<2 {
            if side == 1 && i == 0 { continue }
            let w = CGFloat(r.uniform(9, 12)), h = CGFloat(r.uniform(6, 15)), d = 20 + Float(i) * 17, tone = Double(r.uniform(0.5, 0.78))
            let g = SCNBox(width: w, height: h, length: w, chamferRadius: 0.1), m = material(.white, rough: 0.9)
            m.diffuse.contents = Stage.windows(tone: tone, lit: false, seed: r.int(999), rows: Int(h / 2.6), cols: Int(w / 2.2)).0
            let roof = material(rgb(0.3, 0.3, 0.32), rough: 1); g.materials = [m, m, m, m, roof, roof]
            let n = SCNNode(geometry: g), o: Float = 19 + r.uniform(0, 3)
            n.simdPosition = SIMD3(sx * (side == 0 ? d : o), Float(h) / 2 - 0.08, sz * (side == 0 ? o : d)); root.addChildNode(n)
        } } } }
        var trunks = ConeMesh(), crowns = ConeMesh()
        for sx: Float in [-1, 1] { for sz: Float in [-1, 1] { for i in 0..<7 { for side in 0..<2 {
            let d = 17 + Float(i) * 11 + r.uniform(-1, 1), p = side == 0 ? V2(sx * d, sz * 9.6) : V2(sx * 9.6, sz * d), k = r.uniform(0.6, 0.85)
            trunks.add(p, -0.1, 1.8 * k, 0.2, 0.15, sides: 6, turn: 0)
            for j in 0..<3 { crowns.add(p, (1.2 + Float(j) * 1.2) * k, 2.3 * k, (1.7 - Float(j) * 0.4) * k, 0, sides: 9, turn: Float(j)) }
        } } } }
        root.addChildNode(trunks.node(material(rgb(0.27, 0.19, 0.12), rough: 1))); root.addChildNode(crowns.node(material(rgb(0.15, 0.33, 0.14), rough: 1)))
    }
    private func trafficLight() {
        let dark = material(rgb(0.07, 0.075, 0.08), rough: 0.6)
        func box(_ w: CGFloat, _ h: CGFloat, _ l: CGFloat, _ x: Float, _ y: Float, _ z: Float) {
            let g = SCNBox(width: w, height: h, length: l, chamferRadius: 0.06); g.materials = [dark]; let n = SCNNode(geometry: g); n.simdPosition = SIMD3(x, y, z); light.addChildNode(n)
        }
        box(0.22, 6.2, 0.22, 9.6, 3.1, 7.6); box(0.16, 0.16, 5.4, 9.6, 6.1, 5); box(0.5, 2.9, 1.1, 9.5, 4.9, 2.6)
        for i in 0..<3 {
            let m = SCNMaterial(); m.lightingModel = .constant; lamps.append(m)
            let g = SCNCylinder(radius: 0.38, height: 0.1); g.materials = [m]
            let n = SCNNode(geometry: g); n.simdEulerAngles.z = .pi / 2; n.simdPosition = SIMD3(9.2, 5.8 - Float(i) * 0.9, 2.6); n.castsShadow = false; light.addChildNode(n)
        }
        show(.none)
    }
    /// The chase camera would fly through the traffic light just after the car has passed under it.
    fileprivate func clearView(from eye: SIMD3<Float>) { light.isHidden = simd_distance(SIMD2(eye.x, eye.z), SIMD2(9.2, 2.6)) < 6.5 }
    fileprivate func show(_ s: Signal) {
        let on = [rgb(1, 0.12, 0.1), rgb(1, 0.75, 0.05), rgb(0.15, 1, 0.4)], off = [rgb(0.2, 0.04, 0.04), rgb(0.2, 0.14, 0.02), rgb(0.03, 0.17, 0.07)]
        for i in 0..<3 { lamps[i].diffuse.contents = s.rawValue == i + 1 ? on[i] : off[i] }
    }

    /// Render thread only.
    func prepare(_ t: RoadTrial) {
        props.childNodes.forEach { $0.removeFromParentNode() }; person = nil; legs = []
        let white = material(rgb(0.92, 0.92, 0.88), rough: 0.6)
        if let c = t.parked {
            let n = Stage.vehicle(rgb(0.45, 0.12, 0.13)); n.simdPosition = SIMD3(c.x, 0, c.y); props.addChildNode(n)
        }
        if let x = t.crossingX {
            for i in 0..<8 { slab(x, -4.2 + Float(i) * 1.2, 3, 0.6, 0.013, white, to: props) }
            let made = personNode(coat: rgb(0.85, 0.75, 0.1)), n = made.node; legs = made.legs
            n.simdEulerAngles.y = t.personSide > 0 ? .pi / 2 : -.pi / 2
            props.addChildNode(n); person = n
        }
        if t.test == .closed {
            let red = material(rgb(0.85, 0.1, 0.08), rough: 0.5, glow: rgb(0.15, 0, 0))
            for y: Float in [0.55, 1.05] { for i in 0..<10 {
                let g = SCNBox(width: 0.12, height: 0.3, length: 1, chamferRadius: 0); g.materials = [i % 2 == 0 ? red : white]
                let n = SCNNode(geometry: g); n.simdPosition = SIMD3(Junction.barrierX, y, -4.5 + Float(i)); props.addChildNode(n)
            } }
            board("ROAD CLOSED", rgb(0.75, 0.06, 0.06), .white, SIMD3(Junction.barrierX + 0.2, 1.95, 0), 0.075)
            board(t.diversion < 0 ? "←  DIVERSION" : "DIVERSION  →", rgb(0.98, 0.78, 0.05), .black, SIMD3(Junction.barrierX - 0.6, 3.2, -2.9), 0.075)
        }
    }
    private func board(_ s: String, _ back: NSColor, _ ink: NSColor, _ at: SIMD3<Float>, _ k: Float) {
        let n = signNode(s, back, ink, k); n.simdEulerAngles.y = -.pi / 2; n.simdPosition = at; props.addChildNode(n)
    }
}
/// A flat sign with one line of text, facing +z.
func signNode(_ s: String, _ back: NSColor, _ ink: NSColor, _ k: Float) -> SCNNode {
        let text = SCNText(string: s, extrusionDepth: 0); text.font = .systemFont(ofSize: 10, weight: .heavy); text.flatness = 0.2
        func flat(_ c: NSColor) -> SCNMaterial { let m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = c; m.isDoubleSided = true; return m }
        text.materials = [flat(ink)]
        let b = text.boundingBox, plate = SCNPlane(width: CGFloat(b.max.x - b.min.x) + 8, height: CGFloat(b.max.y - b.min.y) + 6); plate.cornerRadius = 2; plate.materials = [flat(back)]
        let n = SCNNode(), t = SCNNode(geometry: text), p = SCNNode(geometry: plate)
        t.simdPosition = SIMD3(-Float(b.max.x + b.min.x) / 2, -Float(b.max.y + b.min.y) / 2, 0.6); n.addChildNode(p); n.addChildNode(t)
        n.simdScale = SIMD3(repeating: k); return n
}
extension JunctionStage {
    func update(_ r: RoadRun) {
        show(r.signal)
        if let n = person, let q = r.person {
            n.simdPosition = SIMD3(q.x, 0, q.y)
            let swing = r.personWalking ? sin(r.time * 9) * 0.5 : 0
            legs[0].simdEulerAngles.z = swing; legs[1].simdEulerAngles.z = -swing
        }
        let p = SIMD3(r.body.pos.x, 0, r.body.pos.y)
        sun.simdPosition = p + SIMD3(-35, 70, 45); sun.simdLook(at: p, up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
    }
}

/// One network's live view. The interface queues attempts; the render thread runs them.
final class RoadPane: NSObject, SCNSceneRendererDelegate, @unchecked Sendable {
    struct Status: Equatable { var result: RoadResult?, speed: Float = 0, signal: Signal = .none, time: Float = 0, exitWay: Float?, hazard = HazardStatus() }
    let scene = SCNScene(), camera = SCNNode(), family: Family
    private let lock = NSLock(), stage: JunctionStage, car: CarNode
    private var run = RoadRun(RoadTrial(.straight, seed: 1)), brain: Streamer?, fresh = true, paused = false
    private var action = Action(steer: 0, throttle: 0), ticks = 0, debt: Float = 0, last: TimeInterval = 0
    private var eye = SIMD3<Float>(), look = SIMD3<Float>(), log = HazardLog()
    private let hazard = HazardView()

    init(_ f: Family) {
        family = f; stage = JunctionStage(scene); car = CarNode(family: f)
        super.init()
        stage.root.addChildNode(car)
        let c = SCNCamera(); c.zFar = 500; c.zNear = 0.2; c.fieldOfView = 55; c.wantsHDR = true; c.wantsExposureAdaptation = false; c.bloomIntensity = 0.3; c.bloomThreshold = 0.95
        camera.camera = c; scene.rootNode.addChildNode(camera)
    }
    func start(_ t: RoadTrial, _ m: SeqModel?) {
        let r = RoadRun(t), b = m.map(Streamer.init)
        lock.lock(); run = r; brain = b; fresh = true; ticks = 0; debt = 0; lock.unlock()
    }
    /// The hazard appears as soon as there is clear road for it, in the next attempt if need be.
    func drop(_ k: HazardKind, id: Int) { lock.lock(); log.queued = (k, id); lock.unlock() }
    func clearHazards() { lock.lock(); log = HazardLog(); lock.unlock() }
    func setPaused(_ p: Bool) { lock.lock(); paused = p; lock.unlock() }
    var status: Status {
        lock.lock(); defer { lock.unlock() }
        return Status(result: run.result, speed: run.body.speed, signal: run.signal, time: run.time, exitWay: run.exitWay, hazard: log.status(run.hazard))
    }
    func fastForward(_ s: Float) { lock.lock(); for _ in 0..<Int(s / Car.dt) { step() }; lock.unlock() }
    private func step() {
        guard run.result == nil else { return }
        if ticks % Car.controlEvery == 0 {
            let x = run.sense()
            if let b = brain { let o = b.push(x); action = Action(steer: o[0], throttle: o[1]) } else { action = run.teacher() }
        }
        if let q = log.queued, run.drop(q.kind, id: q.id) { log.queued = nil }
        run.advance(action); ticks += 1
        log.count(run.hazard)
    }
    func renderer(_ renderer: any SCNSceneRenderer, updateAtTime t: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        let dt = last == 0 ? 0 : Float(min(0.1, t - last)); last = t
        let snap = fresh
        if fresh { fresh = false; stage.prepare(run.trial) }
        if !paused { debt += dt; while debt >= Car.dt { step(); debt -= Car.dt } }
        stage.update(run); hazard.update(run.hazard, in: stage.root, family: brain == nil ? nil : family)
        let done = run.result != nil
        car.update(run.body, dt: paused || done ? 0 : dt, holding: done, faded: false, headlights: false)
        car.showBeams(!done, run.beamsSeen)
        car.nameTag?.isHidden = true
        let p = SIMD3(run.body.pos.x, 0, run.body.pos.y), h = run.body.heading, d = SIMD3(h.x, 0, h.y)
        let wantEye = p - d * 11 + SIMD3(0, 6, 0), wantLook = p + d * 9 + SIMD3(0, 0.8, 0), k = snap ? 1 : 1 - exp(-dt * 3.5)
        eye += (wantEye - eye) * k; look += (wantLook - look) * min(1, k * 1.5)
        stage.clearView(from: eye)
        camera.simdPosition = eye; camera.simdLook(at: look, up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
    }
}

/// Runs the same attempt in all four views and keeps the running tally.
@MainActor
final class RoadLive: ObservableObject {
    @Published var test: RoadTest = .parked
    @Published var status: [Family: RoadPane.Status] = [:]
    @Published var tally: [RoadTest: [Family: (passed: Int, tried: Int)]] = [:]
    @Published var heard: [Family: String] = [:]
    @Published var paused = false { didSet { panes.values.forEach { $0.setPaused(paused) } } }
    @Published private(set) var trial = RoadTrial(.parked, seed: 1)
    private(set) var networks: [Family: SeqModel] = [:]
    var listeners: [Family: SeqModel] = [:]
    let panes = Dictionary(uniqueKeysWithValues: Family.allCases.map { ($0, RoadPane($0)) })
    private var seed = 1, hazards = 0, counted: Set<Family> = [], doneAt: Date?, typed = false

    var ready: Bool { !networks.isEmpty }
    func racing(_ f: Family) -> Bool { !ready || networks[f] != nil }
    func setNetworks(_ o: [Family: Outcome]) { networks = o.compactMapValues { $0.models["all"] }; tally = [:]; panes.values.forEach { $0.clearHazards() }; begin(test) }
    /// Every car meets the same kind of hazard, from the same side, at the distance it needs to stop.
    func drop(_ k: HazardKind?) {
        let k = k ?? HazardKind.allCases.randomElement()!; hazards += 1
        for f in Family.allCases where racing(f) { panes[f]!.drop(k, id: hazards) }
    }

    func begin(_ t: RoadTest) {
        test = t; seed += 1; typed = false; heard = [:]
        launch { _ in RoadTrial(t, seed: self.seed) }
    }
    /// Each car turns the way its own language network understood.
    func say(_ text: String) {
        seed += 1; typed = true; heard = [:]; test = .straight
        launch { f in
            var t = RoadTrial(.straight, seed: self.seed)
            guard let m = self.listeners[f] else { self.heard[f] = "No language network fits"; return t }
            let p = Language.classify(text, m), k = p.firstIndex(of: p.max()!)!, i = Intent(rawValue: k)!
            t.instruction = i == .left ? -1 : i == .right ? 1 : 0
            self.heard[f] = "Heard “\(i.title)”, \(Int((p[k] * 100).rounded()))% sure"
            return t
        }
    }
    private func launch(_ make: (Family) -> RoadTrial) {
        counted = []; doneAt = nil; status = [:]
        for f in Family.allCases { let t = make(f); trial = t; panes[f]!.start(t, networks[f]) }
    }
    /// Called ten times a second while the page is open.
    func poll() {
        for f in Family.allCases where racing(f) {
            let s = panes[f]!.status
            if status[f] != s { status[f] = s }
            if let r = s.result, ready, !typed, !counted.contains(f) {
                counted.insert(f)
                // An attempt made harder by a hazard does not count towards the scenario's own tally.
                if s.hazard.text != nil && !s.hazard.waiting { continue }
                var c = tally[test]?[f] ?? (0, 0); c.tried += 1; if r == .passed { c.passed += 1 }
                tally[test, default: [:]][f] = c
            }
        }
        let done = Family.allCases.filter(racing).allSatisfy { status[$0]?.result != nil }
        guard done, !paused else { doneAt = nil; return }
        if let d = doneAt { if Date().timeIntervalSince(d) > 2.5 { begin(typed ? .parked : test) } } else { doneAt = Date() }
    }
}
