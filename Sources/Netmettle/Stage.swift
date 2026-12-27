import SceneKit
import NeuroCore

private func rgb(_ r: Double, _ g: Double, _ b: Double) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }

func material(_ c: NSColor, rough: Double = 0.8, metal: Double = 0, glow: NSColor? = nil) -> SCNMaterial {
    let m = SCNMaterial()
    m.lightingModel = .physicallyBased
    m.diffuse.contents = c; m.roughness.contents = rough; m.metalness.contents = metal
    if let glow { m.emission.contents = glow }
    return m
}

extension Family {
    /// Matched to the interface colours. Name tags above the cars carry identity as well.
    var paint: NSColor { [rgb(0.200, 0.549, 0.929), rgb(0.906, 0.400, 0.141), rgb(0, 0.659, 0.533), rgb(0.949, 0.651, 0)][index] }
}

/// The robot car model: chassis, cabin, steering wheels, spinning sensor and visible beams.
final class CarNode: SCNNode {
    private var wheels: [(pivot: SCNNode, spin: SCNNode, front: Bool)] = []
    private let dome = SCNNode(), body = SCNNode(), brake = material(rgb(0.35, 0.02, 0.02), glow: rgb(0.2, 0, 0))
    private(set) var nameTag: SCNNode?
    private var beamNodes: [SCNNode] = [], lamps: [SCNLight] = []
    private var rollAngle: Float = 0, lean: Float = 0, lastSpeed: Float = 0

    init(family: Family?) {
        super.init()
        let color = family?.paint ?? rgb(0.86, 0.87, 0.88)
        let paint = material(color, rough: 0.28, metal: 0.35), dark = material(rgb(0.06, 0.065, 0.075), rough: 0.5)
        let glass = material(rgb(0.03, 0.05, 0.08), rough: 0.08, metal: 0.6)
        func box(_ w: CGFloat, _ h: CGFloat, _ l: CGFloat, _ r: CGFloat, _ m: SCNMaterial, _ x: Float, _ y: Float, _ z: Float) {
            let g = SCNBox(width: w, height: h, length: l, chamferRadius: r); g.chamferSegmentCount = 5; g.materials = [m]
            let n = SCNNode(geometry: g); n.simdPosition = SIMD3(x, y, z); body.addChildNode(n)
        }
        box(4.1, 0.5, 1.8, 0.2, paint, 0, 0.68, 0)
        box(3.7, 0.3, 1.7, 0.1, dark, 0, 0.42, 0)
        box(2.0, 0.55, 1.5, 0.24, glass, -0.25, 1.12, 0)
        box(1.5, 0.1, 1.36, 0.05, paint, -0.25, 1.42, 0)
        box(0.9, 0.06, 1.3, 0.03, dark, 1.35, 0.94, 0)
        let white = material(.white, glow: rgb(1, 0.97, 0.88))
        for z: Float in [-0.62, 0.62] { box(0.08, 0.13, 0.36, 0.03, white, 2.04, 0.74, z); box(0.08, 0.12, 0.4, 0.03, brake, -2.04, 0.76, z) }
        let mast = SCNNode(geometry: SCNCylinder(radius: 0.07, height: 0.25)); mast.geometry?.materials = [dark]
        mast.simdPosition = SIMD3(-0.25, 1.56, 0); body.addChildNode(mast)
        let puck = SCNCylinder(radius: 0.25, height: 0.22); puck.materials = [dark]
        dome.geometry = puck; dome.simdPosition = SIMD3(-0.25, 1.77, 0)
        let eye = SCNNode(geometry: SCNBox(width: 0.06, height: 0.1, length: 0.24, chamferRadius: 0.02))
        eye.geometry?.materials = [material(color, glow: color)]; eye.simdPosition = SIMD3(0.24, 0, 0)
        dome.addChildNode(eye); body.addChildNode(dome)
        addChildNode(body)

        for (x, front): (Float, Bool) in [(1.3, true), (-1.3, false)] { for z: Float in [-0.86, 0.86] {
            let pivot = SCNNode(), spin = SCNNode(); pivot.simdPosition = SIMD3(x, 0.38, z)
            let tyre = SCNCylinder(radius: 0.38, height: 0.28); tyre.materials = [material(rgb(0.04, 0.04, 0.04), rough: 0.95)]
            let rim = SCNCylinder(radius: 0.22, height: 0.3); rim.materials = [material(rgb(0.7, 0.71, 0.73), rough: 0.3, metal: 0.8)]
            let spoke = SCNBox(width: 0.07, height: 0.31, length: 0.36, chamferRadius: 0); spoke.materials = [dark]
            for g in [tyre, rim, spoke] as [SCNGeometry] { let n = SCNNode(geometry: g); n.simdEulerAngles.x = .pi / 2; spin.addChildNode(n) }
            pivot.addChildNode(spin); addChildNode(pivot); wheels.append((pivot, spin, front))
        } }
        for z: Float in [-0.6, 0.6] {
            let l = SCNLight(); l.type = .spot; l.color = rgb(1, 0.95, 0.84); l.intensity = 0
            l.spotInnerAngle = 16; l.spotOuterAngle = 52; l.attenuationEndDistance = 48; l.attenuationFalloffExponent = 1.4
            let n = SCNNode(); n.light = l; n.simdPosition = SIMD3(2.1, 0.85, z)
            n.simdLook(at: SIMD3(13, 0, z * 1.6), up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1)); addChildNode(n); lamps.append(l)
        }
        if let family {
            let text = SCNText(string: family.title, extrusionDepth: 0); text.font = .systemFont(ofSize: 10, weight: .bold); text.flatness = 0.2
            let tm = SCNMaterial(); tm.lightingModel = .constant; tm.diffuse.contents = NSColor.white; tm.isDoubleSided = true; text.materials = [tm]
            let label = SCNNode(geometry: text), b = text.boundingBox, w = CGFloat(b.max.x - b.min.x), h = CGFloat(b.max.y - b.min.y)
            let plate = SCNPlane(width: w + 9, height: h + 6); plate.cornerRadius = 4
            let pm = SCNMaterial(); pm.lightingModel = .constant; pm.diffuse.contents = NSColor(white: 0.08, alpha: 1); plate.materials = [pm]
            let tag = SCNNode(), back = SCNNode(geometry: plate); back.simdPosition.z = -0.4
            label.simdPosition = SIMD3(-Float(b.max.x + b.min.x) / 2, -Float(b.max.y + b.min.y) / 2, 0)
            tag.addChildNode(back); tag.addChildNode(label); tag.simdScale = SIMD3(repeating: 0.028); tag.simdPosition = SIMD3(-0.25, 2.35, 0)
            tag.constraints = [SCNBillboardConstraint()]; tag.enumerateHierarchy { n, _ in n.castsShadow = false }
            nameTag = tag; addChildNode(tag)
        }
        let bm = SCNMaterial(); bm.lightingModel = .constant; bm.diffuse.contents = color; bm.transparency = 0.55; bm.writesToDepthBuffer = false; bm.fogless()
        for b in Car.beams {
            let holder = SCNNode(); holder.simdPosition = SIMD3(0, 0.72, 0); holder.simdEulerAngles.y = -b
            let g = SCNBox(width: 1, height: 0.025, length: 0.045, chamferRadius: 0); g.materials = [bm]
            let n = SCNNode(geometry: g); n.castsShadow = false; holder.addChildNode(n)
            let tip = SCNSphere(radius: 0.14); tip.materials = [bm]
            let t = SCNNode(geometry: tip); t.castsShadow = false; holder.addChildNode(t)
            holder.isHidden = true; addChildNode(holder); beamNodes.append(holder)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(_ c: Chassis, dt: Float, holding: Bool, faded: Bool, headlights: Bool) {
        simdPosition = SIMD3(c.pos.x, 0.03, c.pos.y); simdEulerAngles = SIMD3(0, -c.yaw, 0)
        rollAngle -= c.speed * dt / 0.38
        for w in wheels { w.spin.simdEulerAngles.z = rollAngle; if w.front { w.pivot.simdEulerAngles.y = -c.wheel } }
        dome.simdEulerAngles.y += dt * 9
        let accel = dt > 0 ? (c.speed - lastSpeed) / dt : 0; lastSpeed = c.speed
        lean += (max(-0.05, min(0.05, c.speed * c.yawRate * 0.007)) - lean) * min(1, dt * 6)
        body.simdEulerAngles = SIMD3(-lean, 0, 0)
        brake.emission.contents = accel < -0.8 || holding ? rgb(1, 0.08, 0.05) : rgb(0.25, 0, 0)
        for l in lamps { l.intensity = headlights ? 4500 : 0 }
        opacity = faded ? 0.45 : 1
    }
    func showBeams(_ on: Bool, _ seen: [Float?]) {
        for (i, h) in beamNodes.enumerated() {
            guard on, let d = seen[i], d > 0.3 else { h.isHidden = true; continue }
            h.isHidden = false
            h.childNodes[0].simdScale = SIMD3(d, 1, 1); h.childNodes[0].simdPosition = SIMD3(d / 2, 0, 0); h.childNodes[1].simdPosition = SIMD3(d, 0, 0)
        }
    }
}
private extension SCNMaterial { func fogless() { readsFromDepthBuffer = true; blendMode = .alpha } }

/// Collects tapered cylinders into one mesh.
struct ConeMesh {
    var v: [SCNVector3] = [], n: [SCNVector3] = [], idx: [Int32] = []
    mutating func add(_ p: V2, _ y: Float, _ h: Float, _ r0: Float, _ r1: Float, sides: Int, turn: Float) {
        let base = Int32(v.count), slope = (r0 - r1) / h
        for i in 0...sides {
            let a = turn + Float(i) / Float(sides) * 2 * .pi, c = cos(a), s = sin(a), nn = simd_normalize(SIMD3(c, slope, s))
            for (r, yy) in [(r0, y), (r1, y + h)] { v.append(SCNVector3(p.x + c * r, yy, p.y + s * r)); n.append(SCNVector3(nn.x, nn.y, nn.z)) }
            if i < sides { let q = base + Int32(2 * i); idx += [q, q + 1, q + 2, q + 2, q + 1, q + 3] }
        }
    }
    func node(_ m: SCNMaterial) -> SCNNode {
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: v), SCNGeometrySource(normals: n)], elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        m.isDoubleSided = true; g.materials = [m]
        return SCNNode(geometry: g)
    }
}

/// Collects flat strips that follow a line across the ground into one mesh.
struct RibbonMesh {
    var v: [SCNVector3] = [], idx: [Int32] = []
    mutating func add(_ line: [V2], _ a: Float, _ b: Float, _ y: Float, dash: Bool = false) {
        guard line.count > 1 else { return }
        let base = Int32(v.count), n = line.count
        for i in 0..<n {
            let r = Track.right(simd_normalize(line[min(n - 1, i + 1)] - line[max(0, i - 1)]))
            for l in [a, b] { let p = line[i] + r * l; v.append(SCNVector3(p.x, y, p.y)) }
            if i == n - 1 || dash && i % 8 > 2 { continue }
            let q = base + Int32(2 * i); idx += [q, q + 1, q + 2, q + 1, q + 3, q + 2]
        }
    }
    func node(_ m: SCNMaterial) -> SCNNode {
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: v), SCNGeometrySource(normals: v.map { _ in SCNVector3(0, 1, 0) })],
                            elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        m.isDoubleSided = true; g.materials = [m]
        let n = SCNNode(geometry: g); n.castsShadow = false; return n
    }
}

/// The town in 3D: roads, scenery, sky, weather, and whatever has been put on the roads.
final class Stage {
    let root = SCNNode()
    private let town: Town, condition: Condition, sun = SCNNode(), weather = SCNNode(), props = SCNNode(), pins = SCNNode()
    private var traffic: [SCNNode] = [], routeNode: SCNNode?

    init(town: Town, condition c: Condition) {
        self.town = town; condition = c
        let ground = SCNPlane(width: 2000, height: 2000)
        let gm = material(.white, rough: 1)
        gm.diffuse.contents = Stage.speckle(c.snow ? (0.66, 0.69, 0.74) : (0.27, 0.35, 0.19), spread: c.snow ? 0.05 : 0.09)
        gm.diffuse.wrapS = .repeat; gm.diffuse.wrapT = .repeat; gm.diffuse.contentsTransform = SCNMatrix4MakeScale(160, 160, 1); gm.diffuse.mipFilter = .linear
        ground.materials = [gm]
        let gn = SCNNode(geometry: ground); gn.simdEulerAngles.x = -.pi / 2; gn.simdPosition.y = -0.06; root.addChildNode(gn)

        let wet = c.rain
        let asphalt = material(c.snow ? rgb(0.36, 0.39, 0.43) : wet ? rgb(0.085, 0.09, 0.1) : rgb(0.17, 0.175, 0.185), rough: wet ? 0.22 : c.snow ? 0.4 : 0.92, metal: wet ? 0.15 : 0)
        let path = material(c.snow ? rgb(0.55, 0.58, 0.63) : rgb(0.42, 0.41, 0.39), rough: 1), paint = material(rgb(0.92, 0.92, 0.88), rough: 0.6)
        var edge = RibbonMesh(), tar = RibbonMesh(), lines = RibbonMesh()
        for q in town.roads {
            edge.add(q.line, -6.6, 6.6, -0.03); tar.add(q.line, -Track.halfWidth, Track.halfWidth, 0)
            let mid = town.open(q.id)
            for s: Float in [-1, 1] { lines.add(mid, s * 4.75 - 0.08, s * 4.75 + 0.08, 0.012) }
            // Main roads have a solid double line, side streets a broken one.
            if q.main { lines.add(mid, -0.2, -0.08, 0.012); lines.add(mid, 0.08, 0.2, 0.012) } else { lines.add(mid, -0.07, 0.07, 0.012, dash: true) }
        }
        for a in town.corners { edge.add(a, -6.6, 6.6, -0.03); tar.add(a, -Track.halfWidth, Track.halfWidth, 0) }
        root.addChildNode(edge.node(path)); root.addChildNode(tar.node(asphalt)); root.addChildNode(lines.node(paint))
        scenery(c)
        root.addChildNode(props); root.addChildNode(pins); root.addChildNode(weather)
        precipitation(c)
    }

    private func scenery(_ c: Condition) {
        var r = RNG(99)
        let snow = c.snow, t = town.roads.flatMap(\.line)
        func clear(_ p: V2, _ d: Float) -> Bool { !stride(from: 0, to: t.count, by: 4).contains { simd_distance_squared(t[$0], p) < d * d } }
        func beside(_ a: Float, _ b: Float) -> (p: V2, dir: V2) {
            let q = town.open(r.int(town.roads.count)), i = r.int(q.count - 1), d = simd_normalize(q[i + 1] - q[i])
            return (q[i] + Track.right(d) * (r.chance(0.5) ? 1 : -1) * r.uniform(a, b), d)
        }
        // Blocky town, with lit windows at night.
        var taken: [(V2, Float)] = []
        for _ in 0..<300 where taken.count < 130 {
            let (p, d) = beside(16, 60), wide = r.uniform(8, 15)
            guard clear(p, wide * 0.72 + 6.5), taken.allSatisfy({ simd_distance($0.0, p) > ($0.1 + wide) * 0.72 }) else { continue }
            taken.append((p, wide))
            let h = CGFloat(r.uniform(5, 17)), w = CGFloat(wide), g = SCNBox(width: w, height: h, length: w * 0.8, chamferRadius: 0)
            let tone = Double(r.uniform(0.45, 0.75)), m = material(rgb(tone, tone * 0.95, tone * 0.88), rough: 0.9)
            let tex = Stage.windows(tone: tone, lit: c.night, seed: r.int(9999), rows: Int(h / 2.6), cols: Int(w / 2.2))
            m.diffuse.contents = tex.0; if c.night { m.emission.contents = tex.1 }
            let roof = material(snow ? .white : rgb(0.3, 0.3, 0.32), rough: 1); g.materials = [m, m, m, m, roof, roof]
            let n = SCNNode(geometry: g); n.simdPosition = SIMD3(p.x, Float(h) / 2 - 0.05, p.y); n.simdEulerAngles.y = -atan2(d.y, d.x); root.addChildNode(n)
        }
        // All trees of one colour are merged into a single mesh, so the trees cost four draw calls.
        let greens = [rgb(0.10, 0.25, 0.12), rgb(0.14, 0.31, 0.13), rgb(0.19, 0.33, 0.12)].map { material(snow ? $0.blended(withFraction: 0.55, of: .white)! : $0, rough: 1) }
        var trunks = ConeMesh(), crowns = [ConeMesh](repeating: ConeMesh(), count: 3)
        for k in 0..<900 {
            // Most trees line the roads, the rest fill the landscape.
            let p = k % 3 != 0 ? beside(9, 40).p : V2(r.uniform(-480, 480), r.uniform(-400, 400))
            guard clear(p, 9), taken.allSatisfy({ simd_distance($0.0, p) > $0.1 * 0.75 + 1.5 }) else { continue }
            let w = r.uniform(0.7, 1.7), h = w * r.uniform(0.9, 1.25), kind = r.int(3), turn = r.uniform(0, 1)
            trunks.add(p, -0.1, 1.7 * h, 0.24 * w, 0.18 * w, sides: 6, turn: turn)
            for (j, (rad, tall)) in [(Float(1.9), Float(2.8)), (1.45, 2.4), (0.95, 2.0)].enumerated() {
                crowns[kind].add(p, (1.0 + Float(j) * 1.35) * h, tall * h, rad * w, 0, sides: 9, turn: turn + Float(j))
            }
        }
        for (mesh, m) in zip([trunks] + crowns, [material(rgb(0.27, 0.19, 0.12), rough: 1)] + greens) { root.addChildNode(mesh.node(m)) }
        let hill = SCNSphere(radius: 60); hill.segmentCount = 32; hill.materials = [material(snow ? rgb(0.8, 0.84, 0.9) : rgb(0.25, 0.34, 0.27), rough: 1)]
        for k in 0..<26 {
            let a = Float(k) / 26 * 2 * .pi, d = r.uniform(620, 720), n = SCNNode(geometry: hill)
            n.simdPosition = SIMD3(cos(a) * d, -22, sin(a) * d); n.simdScale = SIMD3(r.uniform(1.3, 2.2), r.uniform(0.8, 1.7), r.uniform(1.3, 2.2)); n.castsShadow = false; root.addChildNode(n)
        }
    }

    // MARK: Things that change during a trip. Render thread only, once the stage is on screen.

    func mark(from a: Int, to b: Int) {
        pins.childNodes.forEach { $0.removeFromParentNode() }
        for (k, place, c) in [("A", a, rgb(0.1, 0.5, 0.25)), ("B", b, rgb(0.75, 0.12, 0.12))] {
            let p = town.places[place].pos, n = SCNNode(); n.simdPosition = SIMD3(p.x, 0, p.y)
            let s = signNode("\(k)  \(town.places[place].name)", c, .white, 0.22); s.simdPosition.y = 15; s.constraints = [SCNBillboardConstraint()]; n.addChildNode(s)
            let pole = SCNNode(geometry: SCNCylinder(radius: 5.2, height: 0.05)); pole.geometry!.materials = [material(c, glow: c)]; pole.opacity = 0.45; pole.simdPosition.y = 0.02
            n.addChildNode(pole); n.enumerateHierarchy { n, _ in n.castsShadow = false }; pins.addChildNode(n)
        }
    }
    func show(_ events: RoadEvents) {
        props.childNodes.forEach { $0.removeFromParentNode() }
        for (road, kinds) in events {
            let line = town.roads[road].line, m = line.count / 2, d = simd_normalize(line[m + 1] - line[m - 1]), n = SCNNode()
            // Along x is along the road.
            n.simdPosition = SIMD3(line[m].x, 0, line[m].y); n.simdEulerAngles.y = -atan2(d.y, d.x); props.addChildNode(n)
            func box(_ w: CGFloat, _ h: CGFloat, _ l: CGFloat, _ m: SCNMaterial, _ x: Float, _ y: Float, _ z: Float) {
                let g = SCNBox(width: w, height: h, length: l, chamferRadius: 0.03); g.materials = [m]; let k = SCNNode(geometry: g); k.simdPosition = SIMD3(x, y, z); n.addChildNode(k)
            }
            func signs(_ s: String, _ back: NSColor, _ ink: NSColor, _ y: Float, _ k: Float, _ off: Float = 0.25) {
                for side: Float in [-1, 1] { let b = signNode(s, back, ink, k); b.simdEulerAngles.y = side * .pi / 2; b.simdPosition = SIMD3(side * off, y, 0); n.addChildNode(b) }
            }
            let white = material(rgb(0.92, 0.92, 0.88), rough: 0.6)
            if kinds.contains(.closure) {
                let red = material(rgb(0.85, 0.1, 0.08), rough: 0.5, glow: rgb(0.25, 0, 0))
                for y: Float in [0.55, 1.05] { for i in 0..<10 { box(0.12, 0.3, 1, i % 2 == 0 ? red : white, 0, y, -4.5 + Float(i)) } }
                signs("ROAD CLOSED", rgb(0.75, 0.06, 0.06), .white, 2.1, 0.085)
            }
            if kinds.contains(.landslide) {
                var r = RNG(road + 5)
                let tones = [rgb(0.36, 0.31, 0.26), rgb(0.43, 0.39, 0.34), rgb(0.28, 0.24, 0.2)].map { material($0, rough: 1) }
                for i in 0..<46 {
                    let z = r.uniform(-6.5, 8), big = r.uniform(0.35, 1.3) * (1 + max(0, z) * 0.07), g = SCNSphere(radius: CGFloat(big)); g.isGeodesic = true; g.segmentCount = 3; g.materials = [tones[i % 3]]
                    let k = SCNNode(geometry: g); k.simdPosition = SIMD3(r.uniform(-3, 3) * (0.5 + (z + 7) / 15), big * 0.55 + max(0, z) * 0.12, z); k.simdEulerAngles = SIMD3(r.uniform(0, 3), r.uniform(0, 3), 0); k.simdScale = SIMD3(1, r.uniform(0.65, 1), r.uniform(0.8, 1.2)); n.addChildNode(k)
                }
            }
            if kinds.contains(.toll), !kinds.contains(where: \.blocks) {
                let blue = material(rgb(0.1, 0.25, 0.5), rough: 0.5), glass = material(rgb(0.05, 0.08, 0.1), rough: 0.1, metal: 0.5)
                for z: Float in [-6, 6] { box(0.35, 5, 0.35, white, 0, 2.5, z); box(2, 1.2, 1.3, blue, 0, 0.6, z * 1.12); box(1.9, 1, 1.2, glass, 0, 1.7, z * 1.12); box(2.3, 0.15, 1.6, white, 0, 2.28, z * 1.12) }
                box(2.4, 0.5, 13.6, blue, 0, 5.2, 0); signs("TOLL  $2", rgb(0.1, 0.25, 0.5), .white, 5.2, 0.1, 1.3)
                for x: Float in [-3, 3] { box(0.4, 0.02, 9.4, white, x, 0.02, 0) }
            }
            if kinds.contains(.ice) {
                var ice = RibbonMesh(); ice.add(Array(line.dropFirst(27).dropLast(27)), -5.6, 5.6, 0.016)
                let m = material(rgb(0.72, 0.87, 0.97), rough: 0.08, metal: 0.1); m.transparency = 0.72; props.addChildNode(ice.node(m))
            }
        }
    }
    /// The followed car's planned route, painted along its lane.
    func showRoute(_ t: Track?, from s: Float, to e: Float, _ c: NSColor) {
        routeNode?.removeFromParentNode(); routeNode = nil
        guard let t, e > s + 5 else { return }
        var mesh = RibbonMesh(); mesh.add(Array(t.pts[t.wrap(Int(s / t.ds))...t.wrap(Int(e / t.ds))]), 2.2, 2.6, 0.022)
        let m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = c; m.transparency = 0.7
        let n = mesh.node(m); root.addChildNode(n); routeNode = n
    }

    static func vehicle(_ color: NSColor) -> SCNNode {
            let n = SCNNode(), m = material(color, rough: 0.4, metal: 0.2), d = material(rgb(0.05, 0.05, 0.06), rough: 0.4)
            func add(_ w: CGFloat, _ h: CGFloat, _ l: CGFloat, _ m: SCNMaterial, _ x: Float, _ y: Float, _ z: Float = 0) {
                let g = SCNBox(width: w, height: h, length: l, chamferRadius: 0.12); g.materials = [m]; let k = SCNNode(geometry: g); k.simdPosition = SIMD3(x, y, z); n.addChildNode(k)
            }
            add(2.6, 1.7, 1.7, m, -0.3, 1.2); add(1.0, 1.1, 1.6, m, 1.4, 0.9); add(0.5, 0.45, 1.4, d, 1.7, 1.25); add(3.2, 0.4, 1.75, d, 0.1, 0.35)
            let tail = material(rgb(0.5, 0, 0), glow: rgb(0.9, 0.05, 0.05)); for z: Float in [-0.65, 0.65] { add(0.06, 0.2, 0.2, tail, -1.62, 0.8, z) }
            return n
    }
    /// The jam that the followed car meets.
    func moveTraffic(_ w: World?) {
        let o = w?.obstacles ?? []
        while traffic.count > o.count { traffic.removeLast().removeFromParentNode() }
        while traffic.count < o.count {
            let n = Stage.vehicle([rgb(0.78, 0.76, 0.7), rgb(0.45, 0.12, 0.13), rgb(0.35, 0.37, 0.42)][traffic.count % 3]); root.addChildNode(n); traffic.append(n)
        }
        for (n, o) in zip(traffic, o) {
            let q = w!.track.point(s: w!.obstacleS(o), lateral: o.lateral)
            n.simdPosition = SIMD3(q.p.x, 0, q.p.y); n.simdEulerAngles = SIMD3(0, -q.yaw, 0)
        }
    }

    private func precipitation(_ c: Condition) {
        guard c.rain || c.snow else { return }
        let p = SCNParticleSystem()
        p.emitterShape = SCNBox(width: 60, height: 1, length: 60, chamferRadius: 0); p.birthLocation = .volume
        p.emittingDirection = SCNVector3(0, -1, 0); p.isAffectedByGravity = false; p.isLightingEnabled = false
        if c.rain {
            p.birthRate = 5200; p.particleLifeSpan = 0.75; p.particleVelocity = 30; p.particleSize = 0.011; p.stretchFactor = 0.035
            p.particleColor = NSColor(white: 0.85, alpha: 0.42); p.spreadingAngle = c.gust > 0 ? 7 : 2; p.warmupDuration = 1
        } else {
            p.birthRate = 1500; p.particleLifeSpan = 5; p.particleVelocity = 4; p.particleVelocityVariation = 1.5; p.particleSize = 0.05
            p.particleImage = Stage.flake
            p.particleColor = NSColor(white: 1, alpha: 0.9); p.spreadingAngle = 25; p.warmupDuration = 5
        }
        weather.addParticleSystem(p)
    }

    func light(_ scene: SCNScene, _ cam: SCNNode) {
        let c = condition
        let gloomy = c.rain || c.range < 15
        let top: (Double, Double, Double), low: (Double, Double, Double)
        if c.night { top = (0.012, 0.02, 0.05); low = (0.05, 0.07, 0.13) }
        else if c.range < 15 { top = (0.72, 0.75, 0.78); low = (0.74, 0.76, 0.78) }
        else if c.rain { top = (0.36, 0.41, 0.47); low = (0.56, 0.6, 0.64) }
        else if c.snow { top = (0.6, 0.69, 0.8); low = (0.85, 0.89, 0.93) }
        else { top = (0.16, 0.38, 0.72); low = (0.74, 0.85, 0.93) }
        let sky = Stage.sky(top, low, stars: c.night && !c.rain)
        scene.background.contents = sky; scene.lightingEnvironment.contents = sky; scene.lightingEnvironment.intensity = c.night ? 1.6 : 1.1
        scene.fogColor = rgb(low.0, low.1, low.2)
        // Fog closes in at roughly the distance the sensors lose sight.
        scene.fogStartDistance = c.range < 15 ? 6 : c.night ? 40 : c.rain ? 30 : 160
        scene.fogEndDistance = c.range < 15 ? 48 : c.night ? 230 : c.rain ? 210 : c.snow ? 330 : 900
        scene.fogDensityExponent = 1
        let l = SCNLight(); l.type = .directional; l.color = c.night ? rgb(0.55, 0.65, 0.95) : rgb(1, 0.96, 0.88)
        l.intensity = c.night ? 260 : gloomy ? 380 : 1050
        l.castsShadow = true; l.shadowMode = .deferred; l.shadowMapSize = CGSize(width: 2048, height: 2048); l.shadowSampleCount = 8; l.shadowRadius = 3
        l.shadowColor = NSColor(white: 0, alpha: gloomy || c.night ? 0.3 : 0.55); l.orthographicScale = 45; l.zFar = 220; l.zNear = 1; l.automaticallyAdjustsShadowProjection = false
        sun.light = l; root.addChildNode(sun)
    }
    func follow(_ p: SIMD3<Float>) {
        sun.simdPosition = p + SIMD3(45, 70, 35); sun.simdLook(at: p, up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
        weather.simdPosition = p + SIMD3(0, condition.snow ? 16 : 18, 0)
    }

    /// Particles live in the scene, not the node, so they must be cleared before the stage is swapped.
    func tearDown() { weather.removeAllParticleSystems(); root.removeFromParentNode() }

    // MARK: Painted textures

    private static let flake: NSImage = image(32, 32) { g in
        let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [NSColor.white.cgColor, NSColor(white: 1, alpha: 0).cgColor] as CFArray, locations: [0.3, 1])!
        g.drawRadialGradient(grad, startCenter: CGPoint(x: 16, y: 16), startRadius: 0, endCenter: CGPoint(x: 16, y: 16), endRadius: 16, options: [])
    }

    private static func image(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> NSImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(c)
        return NSImage(cgImage: c.makeImage()!, size: NSSize(width: w, height: h))
    }
    static func speckle(_ c: (Double, Double, Double), spread: Double) -> NSImage {
        image(256, 256) { g in
            g.setFillColor(rgb(c.0, c.1, c.2).cgColor); g.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
            var r = RNG(5)
            for _ in 0..<9000 {
                let k = Double(r.uniform(-1, 1)) * spread
                g.setFillColor(rgb(min(1, max(0, c.0 + k)), min(1, max(0, c.1 + k)), min(1, max(0, c.2 + k * 0.7))).withAlphaComponent(0.6).cgColor)
                g.fill(CGRect(x: r.int(256), y: r.int(256), width: 1 + r.int(4), height: 1 + r.int(4)))
            }
        }
    }
    static func sky(_ a: (Double, Double, Double), _ b: (Double, Double, Double), stars: Bool) -> NSImage {
        image(1024, 512) { g in
            let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [rgb(b.0, b.1, b.2).cgColor, rgb(b.0, b.1, b.2).cgColor, rgb(a.0, a.1, a.2).cgColor] as CFArray, locations: [0, 0.5, 0.92])!
            g.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: 512), options: [])
            guard stars else { return }
            var r = RNG(3)
            for _ in 0..<420 { g.setFillColor(NSColor(white: 1, alpha: Double(r.uniform(0.2, 0.9))).cgColor); g.fill(CGRect(x: r.int(1024), y: 290 + r.int(222), width: 1, height: 1)) }
        }
    }
    static func windows(tone: Double, lit: Bool, seed: Int, rows: Int, cols: Int) -> (NSImage, NSImage) {
        func draw(_ glow: Bool) -> NSImage {
            image(cols * 24, rows * 28) { g in
                var r = RNG(seed)
                g.setFillColor((glow ? NSColor.black : rgb(tone, tone * 0.95, tone * 0.88)).cgColor); g.fill(CGRect(x: 0, y: 0, width: cols * 24, height: rows * 28))
                for y in 0..<rows { for x in 0..<cols {
                    let on = lit && r.chance(0.4)
                    g.setFillColor((on ? rgb(1, 0.8, 0.45) : glow ? .black : rgb(0.17, 0.22, 0.28)).cgColor); g.fill(CGRect(x: x * 24 + 6, y: y * 28 + 7, width: 12, height: 15))
                } }
            }
        }
        return (draw(false), draw(true))
    }
}
