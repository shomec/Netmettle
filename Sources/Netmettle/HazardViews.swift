import SwiftUI
import SceneKit
import NeuroCore

/// A walking figure with legs that swing from the hip.
func personNode(coat c: NSColor) -> (node: SCNNode, legs: [SCNNode]) {
    func tone(_ r: Double, _ g: Double, _ b: Double) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }
    let n = SCNNode(), skin = material(tone(0.72, 0.52, 0.4)), coat = material(c), jeans = material(tone(0.13, 0.18, 0.32), rough: 0.9)
    func part(_ g: SCNGeometry, _ m: SCNMaterial, _ y: Float) { g.materials = [m]; let k = SCNNode(geometry: g); k.simdPosition = SIMD3(0, y, 0); n.addChildNode(k) }
    part(SCNCapsule(capRadius: 0.25, height: 0.85), coat, 1.2); part(SCNSphere(radius: 0.16), skin, 1.76)
    let legs = [Float(-0.12), 0.12].map { z -> SCNNode in
        let hip = SCNNode(); hip.simdPosition = SIMD3(0, 0.88, z)
        let leg = SCNCapsule(capRadius: 0.1, height: 0.88); leg.materials = [jeans]
        let k = SCNNode(geometry: leg); k.simdPosition.y = -0.44; hip.addChildNode(k); n.addChildNode(hip); return hip
    }
    n.simdScale = SIMD3(repeating: 1.1)
    return (n, legs)
}

/// A hazard on the road, with a ring in the colour of the car it belongs to. Render thread only.
final class HazardNode: SCNNode {
    let hazardID: Int
    private let thing = SCNNode(), ring = SCNNode()
    private var legs: [SCNNode] = [], lamps: [SCNMaterial] = [], falls = false

    init(_ z: Hazard, family: Family?) {
        hazardID = z.id
        super.init()
        let orange = NSColor(srgbRed: 1, green: 0.45, blue: 0.05, alpha: 1)
        switch z.kind {
        case .car:
            thing.addChildNode(Stage.vehicle(NSColor(srgbRed: 0.42, green: 0.45, blue: 0.5, alpha: 1)))
            for x: Float in [-1.66, 1.98] { for s: Float in [-0.72, 0.72] {
                let m = material(orange); lamps.append(m)
                let g = SCNBox(width: 0.1, height: 0.22, length: 0.26, chamferRadius: 0.03); g.materials = [m]
                let n = SCNNode(geometry: g); n.simdPosition = SIMD3(x, 1.08, s); thing.addChildNode(n)
            } }
        case .person:
            let p = personNode(coat: NSColor(srgbRed: 0.85, green: 0.15, blue: 0.2, alpha: 1)); legs = p.legs
            p.node.simdEulerAngles.y = z.side > 0 ? .pi / 2 : -.pi / 2; thing.addChildNode(p.node)
        case .crates:
            falls = true
            for (w, x, y, s, turn): (CGFloat, Float, Float, Float, Float) in [(1, 0, 0.5, -0.45, 0.2), (0.9, 0.15, 0.45, 0.62, -0.35), (0.8, 0.05, 1.4, 0, 0.6), (0.6, -0.8, 0.3, 0.1, 0.9)] {
                let g = SCNBox(width: w, height: w, length: w, chamferRadius: 0.04); g.materials = [material(NSColor(srgbRed: 0.68, green: 0.46, blue: 0.22, alpha: 1))]
                let band = SCNBox(width: w + 0.03, height: 0.1, length: w + 0.03, chamferRadius: 0.01); band.materials = [material(NSColor(srgbRed: 0.32, green: 0.2, blue: 0.09, alpha: 1))]
                let n = SCNNode(geometry: g); n.addChildNode(SCNNode(geometry: band)); n.simdPosition = SIMD3(x, y, s); n.simdEulerAngles.y = turn; thing.addChildNode(n)
            }
        }
        addChildNode(thing)
        let t = SCNTorus(ringRadius: z.kind == .car ? 2.3 : 1.4, pipeRadius: 0.07), m = SCNMaterial()
        m.lightingModel = .constant; m.diffuse.contents = family?.paint ?? NSColor.white; t.materials = [m]
        ring.geometry = t; ring.castsShadow = false; ring.simdPosition.y = 0.06; addChildNode(ring)
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(_ z: Hazard, mine: Bool) {
        simdPosition = SIMD3(z.pos.x, 0, z.pos.y); simdEulerAngles.y = -atan2(z.dir.y, z.dir.x)
        let swing = z.walking ? sin(z.age * 13) * 0.75 : 0
        if legs.count == 2 { legs[0].simdEulerAngles.z = swing; legs[1].simdEulerAngles.z = -swing }
        let blink = Int(z.age * 3) % 2 == 0
        for m in lamps { m.emission.contents = blink ? NSColor.orange : NSColor.black }
        if falls { let left = max(0, 1 - z.age / 0.35); thing.simdPosition.y = 6 * left * (2 - left) }
        opacity = CGFloat(max(0, min(1, 3 - z.sinceOutcome))) * (mine ? 1 : 0.3)
    }
}

/// Keeps a car's hazard on screen in step with the simulation. Render thread only.
final class HazardView {
    private var node: HazardNode?
    func clear() { node?.removeFromParentNode(); node = nil }
    func update(_ z: Hazard?, in root: SCNNode, family: Family?, mine: Bool = true) {
        guard let z, z.sinceOutcome < 3 else { node?.removeFromParentNode(); node = nil; return }
        if node?.hazardID != z.id {
            node?.removeFromParentNode()
            let n = HazardNode(z, family: family); root.addChildNode(n); node = n
        }
        node!.update(z, mine: mine)
    }
}

/// What the interface shows about one car's latest hazard and its running total.
struct HazardStatus: Equatable {
    var text: String?, outcome: HazardOutcome?, waiting = false
    var stats = HazardStats()
    var handled: Int { stats.count(.handled) }
    var faced: Int { stats.faced() }
    var total: String? { faced == 0 ? nil : "Hazards handled: \(handled) of \(faced)" }
}

/// Tracks one car's hazards on the simulation side.
struct HazardLog {
    var queued: (kind: HazardKind, id: Int)?, stats = HazardStats()
    private var counted = 0
    mutating func count(_ z: Hazard?) {
        guard let z, let o = z.outcome, z.id != counted else { return }
        counted = z.id; stats.add(z, o)
    }
    func status(_ z: Hazard?) -> HazardStatus {
        HazardStatus(text: queued.map { "\($0.kind.title) coming up" } ?? z?.summary, outcome: queued == nil ? z?.outcome : nil, waiting: queued != nil, stats: stats)
    }
}

struct HazardLabel: View {
    let status: HazardStatus
    var body: some View {
        if let t = status.text {
            Label(t, systemImage: status.outcome == nil ? "exclamationmark.triangle.fill" : status.outcome == .handled ? "checkmark.circle.fill" : "xmark.octagon.fill")
        }
    }
}

struct HazardBar: View {
    let drop: (HazardKind?) -> Void
    var body: some View {
        HStack(spacing: 6) {
            Text("Add a hazard").font(.callout).foregroundStyle(.secondary).fixedSize()
            ForEach(HazardKind.allCases) { k in Button { drop(k) } label: { Label(k.title, systemImage: k.symbol) }.help("Put this in front of every car now") }
            Button { drop(nil) } label: { Label("Surprise", systemImage: "shuffle") }.help("Pick a hazard at random")
        }.lineLimit(1)
    }
}

/// Results page: how each network coped with sudden hazards, live and in a fixed test.
struct HazardResults: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var live: LiveTrip
    @ObservedObject var road: RoadLive
    let task: TaskKind

    private var yours: [Family: HazardStats] {
        if task == .road { return road.panes.mapValues { $0.status.hazard.stats } }
        return Dictionary(uniqueKeysWithValues: live.states.compactMap { s in s.family.map { ($0, s.hazard.stats) } })
    }
    var body: some View {
        let mine = yours, page = task == .drive ? Page.navigate : .road
        Panel {
            Text("Sudden hazards").font(.headline)
            Text("How each car coped with hazards that appeared without warning. The networks trained on sudden hazards, but not on the ones in the standard test.").font(.callout).foregroundStyle(.secondary)
            HStack { Text("Hazards you added").fontWeight(.semibold); Spacer(); Button("Open \(page.title)") { model.page = page } }.padding(.top, 6)
            if mine.values.contains(where: { $0.faced() > 0 }) {
                HazardTable(stats: mine, live: true, fits: fits)
                Text("Hazards avoided out of hazards met since the last training. Cars can meet different numbers if one is still waiting for clear road.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("None yet. Open \(page.title) and add a hazard while the cars are moving.").foregroundStyle(.secondary)
            }
            Divider().padding(.vertical, 4)
            HStack {
                Text("Standard hazard test").fontWeight(.semibold); Spacer()
                if model.hazardTesting == task { ProgressView().controlSize(.small) }
                Button(model.hazardTests[task] == nil ? "Run test" : "Run again") { model.testHazards(task) }.disabled(model.busy)
            }
            if let t = model.hazardTests[task] {
                HazardTable(stats: t, live: false, fits: fits)
                Text("Percentage avoided, out of about 60 of each kind. Every network meets the same planned hazards, so use this one to compare them.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(model.hazardTesting == task ? "Testing all four networks." : "Puts the same planned hazards, about 60 of each kind, in front of every network. A few live hazards are too few to compare networks fairly.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private func fits(_ f: Family) -> Bool { model.results[task]?.outcomes[f]?.models["all"] != nil }
}

struct HazardTable: View {
    let stats: [Family: HazardStats], live: Bool, fits: (Family) -> Bool
    var body: some View {
        Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 6) {
            GridRow { Text("Avoided").gridColumnAlignment(.leading).foregroundStyle(.secondary); ForEach(Family.allCases) { FamilyLabel(family: $0) } }
            ForEach(HazardKind.allCases) { k in row(k.title, k.symbol) { share($0, k) } }
            row("All hazards", "sum") { share($0, nil) }.fontWeight(.semibold)
            Divider().gridCellUnsizedAxes(.horizontal)
            GridRow { Text("When it went wrong").foregroundStyle(.secondary); ForEach(Family.allCases) { _ in Text("") } }
            ForEach(HazardOutcome.allCases.filter { $0 != .handled }, id: \.self) { o in row(o.title, nil) { "\($0.count(o))" } }
            if live {
                Divider().gridCellUnsizedAxes(.horizontal)
                GridRow { Text("When avoided, on average").foregroundStyle(.secondary); ForEach(Family.allCases) { _ in Text("") } }
                row("Closest gap", nil) { $0.averageGap.map { String(format: "%.1f m", $0) } ?? "–" }
                row("Lowest speed", nil) { $0.averageSlowest.map { String(format: "%.0f mph", $0) } ?? "–" }
            }
        }.font(.callout)
    }
    private func share(_ s: HazardStats, _ k: HazardKind?) -> String {
        let n = s.faced(k), ok = s.count(.handled, k)
        return n == 0 ? "–" : live ? "\(ok) of \(n)" : "\(Int((100 * Double(ok) / Double(n)).rounded()))%"
    }
    private func row(_ t: String, _ symbol: String?, _ value: @escaping (HazardStats) -> String) -> some View {
        GridRow {
            if let symbol { Label(t, systemImage: symbol) } else { Text(t) }
            ForEach(Family.allCases) { f in Text(fits(f) ? value(stats[f] ?? HazardStats()) : "No fit").monospacedDigit().foregroundStyle(fits(f) ? .primary : .secondary) }
        }
    }
}
