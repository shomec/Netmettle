import SwiftUI
import SceneKit
import NeuroCore

struct TripSceneView: NSViewRepresentable {
    let live: LiveTrip
    func makeNSView(context: Context) -> SCNView {
        let v = SCNView()
        v.scene = live.scene; v.pointOfView = live.cameraNode; v.delegate = live
        v.isPlaying = true; v.rendersContinuously = true; v.preferredFramesPerSecond = 60; v.antialiasingMode = .multisampling4X
        v.setAccessibilityLabel("Live 3D view of the robot cars crossing the town")
        return v
    }
    func updateNSView(_ v: SCNView, context: Context) {}
    static func dismantleNSView(_ v: SCNView, coordinator: ()) { v.delegate = nil; v.scene = nil }
}

struct NavigateView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var live: LiveTrip
    @Local private var command = ""
    @Local private var column: TaskKind = .drive

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                planner
                ZStack(alignment: .topLeading) {
                    TripSceneView(live: live)
                    HStack(alignment: .top) { scoreboard; Spacer(minLength: 8); RouteList() }.padding(12)
                }.frame(minHeight: 250)
                Divider()
                HStack(alignment: .top, spacing: 12) {
                    TownMap().frame(minWidth: 270, maxWidth: .infinity).frame(height: 268)
                    controls.frame(width: 306, height: 268, alignment: .top)
                }.padding(12).background(Color(nsColor: .windowBackgroundColor))
            }
            Divider()
            VStack(spacing: 0) {
                Picker("Network", selection: $column) { Text("Driving").tag(TaskKind.drive); Text("Route choice").tag(TaskKind.route) }
                    .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 16).padding(.top, 12)
                NetworkColumn(task: column)
            }.frame(width: 262).background(Color(nsColor: .windowBackgroundColor))
        }
        .toolbar {
            ToolbarItemGroup {
                Picker("Camera", selection: $live.camera) { ForEach(CameraMode.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                Toggle("Sensor beams", systemImage: "dot.radiowaves.forward", isOn: $live.beams).help("Show what the followed car senses")
                Button(live.paused ? "Resume" : "Pause", systemImage: live.paused ? "play.fill" : "pause.fill") { live.paused.toggle() }
                    .help(live.paused ? "Resume" : "Pause")
            }
        }
    }

    // MARK: Where to, and how

    private func places(_ title: String, _ now: Int, _ set: @escaping (Int) -> Void) -> some View {
        Picker(title, selection: Binding(get: { now }, set: set)) {
            ForEach(LiveTrip.town.places.sorted { $0.name < $1.name }) { Text($0.name).tag($0.id) }
        }.frame(minWidth: 110, maxWidth: 170) // fixedSize() squashes a pop-up to one letter in a live window
    }
    private var planner: some View {
        HStack(spacing: 10) {
            places("A", live.from) { live.setTrip(from: $0) }.help("Starting point")
            Button { live.swapEnds() } label: { Image(systemName: "arrow.left.arrow.right") }.help("Swap A and B").accessibilityLabel("Swap A and B")
            places("B", live.to) { live.setTrip(to: $0) }.help("Destination")
            Picker("Win by", selection: Binding(get: { live.goal }, set: { live.setTrip(goal: $0) })) { ForEach(TripGoal.allCases) { Text($0.title).tag($0) } }
                .labelsHidden().frame(minWidth: 130, maxWidth: 170).help("What the cars try to keep as low as possible")
            Spacer(minLength: 0).layoutPriority(-1)
            Button(live.running ? "Restart trip" : "Start trip") { live.start() }.buttonStyle(.borderedProminent).fixedSize()
        }.padding(.horizontal, 12).padding(.vertical, 8).background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: How they are doing

    private var scoreboard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(headline).font(.headline).fixedSize(horizontal: false, vertical: true)
            if live.states.first?.family == nil {
                Text(model.busy ? "The teacher is driving while the networks learn." : "The teacher is driving. Train the networks to compare them.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(live.states) { s in row(s) }
        }
        .padding(10).frame(width: 236, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
    private var over: Bool { !live.states.isEmpty && live.states.allSatisfy { $0.end != nil } }
    private var headline: String {
        guard over else { return live.running ? "\(name(live.from)) to \(name(live.to))" : "Ready to leave \(name(live.from))" }
        guard let w = live.states.first(where: \.clean) else { return "No winner: no car arrived without a crash" }
        let f = w.family?.title ?? "Teacher"
        return live.goal == .time ? "\(f) wins in \(minutes(w.clock))" : "\(f) wins over \(miles(w.distance))"
    }
    private func name(_ p: Int) -> String { LiveTrip.town.places[p].name }

    @ViewBuilder private func row(_ s: TripState) -> some View {
        let on = s.family == nil || live.follow == s.family
        Button { if let f = s.family { live.follow = f } } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    if let f = s.family { FamilyLabel(family: f) } else { Text("Teacher").fontWeight(.semibold) }
                    if on, s.family != nil { Image(systemName: "video.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Following") }
                    Spacer()
                    Text(live.goal == .time ? minutes(s.clock) : miles(s.distance)).monospacedDigit().fontWeight(.semibold)
                }
                HStack {
                    Text(status(s)); Spacer()
                    Text(live.goal == .time ? miles(s.distance) : minutes(s.clock))
                }.font(.caption).monospacedDigit().foregroundStyle(.secondary)
                if !tags(s).isEmpty { Text(tags(s)).font(.caption).foregroundStyle(.secondary) }
                if s.hazard.text != nil, s.end == nil { HazardLabel(status: s.hazard).font(.caption) }
                if let h = s.heard { Label(h, systemImage: "ear").font(.caption) }
            }
            .padding(6).background(on ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
        }.buttonStyle(.plain).help(s.family.map { "Follow the \($0.title) car" } ?? "")
    }
    private func status(_ s: TripState) -> String {
        switch s.end {
        case .arrived: return s.clean ? "Arrived safely" : "Arrived after \(s.crashes == 1 ? "a crash" : "\(s.crashes) crashes")"
        case .outOfTime: return "Ran out of time"
        case .noRoute: return "No way through"
        case nil: break
        }
        if !s.started { return live.running ? "About to leave" : "Waiting" }
        if s.recovering { return "Recovering from a crash" }
        if s.turning { return "Road blocked, turning back" }
        return (s.note ?? "\(miles(s.remaining)) to go") + ", \(Int(s.speed * 2.23694)) mph" + (s.dark ? ", sensors dark" : "")
    }
    private func tags(_ s: TripState) -> String {
        var t: [String] = []
        if s.crashes > 0, s.end != .arrived { t.append(s.crashes == 1 ? "1 crash" : "\(s.crashes) crashes") }
        if s.reroutes > 0 { t.append(s.reroutes == 1 ? "Changed route" : "Changed route \(s.reroutes) times") }
        if s.turnedBack > 0 { t.append(s.turnedBack == 1 ? "Turned back" : "Turned back \(s.turnedBack) times") }
        if s.tolls > 0 { t.append("$\(s.tolls * 2) tolls") }
        if s.missedTolls > 0 { t.append("\(s.missedTolls) unpaid, +\(s.missedTolls * 10) s") }
        return t.joined(separator: " · ")
    }

    // MARK: Hazards and routes

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Add to the road ahead").font(.callout.weight(.semibold)); Spacer()
                Button("Clear all") { live.clearEvents() }.controlSize(.small).disabled(live.events.isEmpty)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 5), GridItem(.flexible(), spacing: 5)], spacing: 5) {
                ForEach(RoadEvent.allCases) { e in chip(e.title, e.symbol, false) { live.ahead(e) }.help(e.detail + ".") }
                chip("Night", "moon.stars.fill", live.weather.night) { live.setWeather(live.weather.night ? Condition.named("clear") : Condition.named("night")) }.help("Poor lighting: sensors see 20 m instead of 40 m")
                Menu {
                    ForEach(LiveTrip.weathers) { c in Button { live.setWeather(c) } label: { Label(c.title, systemImage: c.symbol) } }
                } label: { Label(live.weather.title, systemImage: live.weather.symbol).font(.caption) }.help("Weather and light")
            }
            Text(live.notice ?? "Or click any road on the map.").font(.caption).foregroundStyle(live.notice == nil ? .secondary : .primary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Image(systemName: "text.bubble").foregroundStyle(.secondary)
                TextField("Tell the cars, such as “stop the car”", text: $command).textFieldStyle(.roundedBorder).onSubmit(send)
                Button("Send", action: send).disabled(command.trimmingCharacters(in: .whitespaces).isEmpty)
            }.controlSize(.small).disabled(!live.canListen || live.states.first?.family == nil)
        }
    }
    private func chip(_ t: String, _ symbol: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Label(t, systemImage: symbol).font(.caption.weight(on ? .semibold : .regular)).lineLimit(1)
                .padding(.horizontal, 7).frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                .background(on ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func send() {
        guard !command.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        live.say(command); command = ""
    }
}

/// The town from above. Click a place to start or finish there, or a road to change what is on it.
struct TownMap: View {
    @EnvironmentObject var live: LiveTrip
    enum Spot: Hashable, Identifiable { case place(Int), road(Int); var id: Self { self } }
    @Local private var picked: Spot?
    @Local private var anchor = CGPoint.zero
    @Local private var hover: Spot?

    private static let box: (lo: V2, hi: V2) = {
        let p = LiveTrip.town.places.map(\.pos)
        return (p.reduce(p[0], { simd_min($0, $1) }), p.reduce(p[0], { simd_max($0, $1) }))
    }()
    private struct Frame {
        let k: CGFloat, off: CGPoint
        init(_ s: CGSize) {
            let w = TownMap.box.hi - TownMap.box.lo
            // Fixed margins, so the outer names fit at any size: 34 points each side, 14 above and 24 below.
            k = max(0.01, min((s.width - 68) / CGFloat(w.x), (s.height - 38) / CGFloat(w.y)))
            off = CGPoint(x: (s.width - CGFloat(w.x) * k) / 2, y: 14 + (s.height - 38 - CGFloat(w.y) * k) / 2)
        }
        func callAsFunction(_ p: V2) -> CGPoint { CGPoint(x: off.x + CGFloat(p.x - TownMap.box.lo.x) * k, y: off.y + CGFloat(p.y - TownMap.box.lo.y) * k) }
    }

    var body: some View {
        GeometryReader { g in
            let f = Frame(g.size), town = LiveTrip.town
            ZStack {
                Canvas { c, _ in draw(c, f, town) }
                ForEach(live.events.sorted { $0.key < $1.key }, id: \.key) { road, kinds in
                    HStack(spacing: 1) { ForEach(RoadEvent.allCases.filter(kinds.contains)) { Image(systemName: $0.symbol) } }
                        .font(.system(size: 9, weight: .bold)).foregroundStyle(.white).padding(3)
                        .background(kinds.contains(where: \.blocks) ? Color(light: 0xb3261e, dark: 0xb3261e) : Color(white: 0.25), in: Capsule())
                        .position(f(town.roads[road].line[town.roads[road].line.count / 2])).allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { ph in if case .active(let q) = ph { hover = spot(q, f, town) } else { hover = nil } }
            .gesture(SpatialTapGesture().onEnded { t in anchor = t.location; picked = spot(t.location, f, town) })
            .popover(item: $picked, attachmentAnchor: .rect(.rect(CGRect(x: anchor.x - 4, y: anchor.y - 4, width: 8, height: 8)))) { menu($0, town) }
        }
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain).accessibilityLabel("Map of the town")
    }

    private func spot(_ q: CGPoint, _ f: Frame, _ t: Town) -> Spot? {
        func far(_ p: V2) -> CGFloat { let a = f(p); return hypot(a.x - q.x, a.y - q.y) }
        if let p = t.places.min(by: { far($0.pos) < far($1.pos) }), far(p.pos) < 13 { return .place(p.id) }
        let near = t.roads.map { r in (r.id, r.line.reduce(CGFloat.infinity) { min($0, far($1)) }) }.min { $0.1 < $1.1 }!
        return near.1 < 11 ? .road(near.0) : nil
    }

    private func draw(_ c: GraphicsContext, _ f: Frame, _ t: Town) {
        func path(_ l: [V2], _ off: CGFloat = 0) -> Path {
            Path { p in for i in stride(from: 0, to: l.count, by: 6).map({ $0 }) + [l.count - 1] {
                let a = f(l[i]), d = l[min(l.count - 1, i + 1)] - l[max(0, i - 1)], n = d / max(0.01, (d.x * d.x + d.y * d.y).squareRoot())
                let q = CGPoint(x: a.x - CGFloat(n.y) * off, y: a.y + CGFloat(n.x) * off)
                if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
            } }
        }
        for r in t.roads {
            let on = hover == .road(r.id) || picked == .road(r.id)
            c.stroke(path(r.line), with: .color(.primary.opacity(on ? 0.45 : r.main ? 0.24 : 0.13)), style: .init(lineWidth: r.main ? 9 : 6, lineCap: .round))
        }
        // Each car's own plan, side by side where they share a road.
        let cars = live.states.filter { $0.end == nil }
        for s in cars {
            let k = s.family?.index ?? 1, color = s.family?.color ?? .primary
            for l in s.route { c.stroke(path(t.roads[l.road].line, (CGFloat(k) - 1.5) * 2.6), with: .color(color), style: .init(lineWidth: 2, lineCap: .round)) }
        }
        for p in t.places {
            let q = f(p.pos), end = p.id == live.from ? "A" : p.id == live.to ? "B" : nil, r: CGFloat = end == nil ? (hover == .place(p.id) ? 5 : 3) : 9
            c.fill(Path(ellipseIn: CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r)), with: .color(end == "A" ? Color(light: 0x1b7f3b, dark: 0x1b7f3b) : end == "B" ? Color(light: 0xb3261e, dark: 0xb3261e) : .secondary))
            if let end { c.draw(Text(end).font(.system(size: 11, weight: .bold)).foregroundStyle(.white), at: q) }
            c.draw(Text(p.name).font(.system(size: 9, weight: end == nil ? .regular : .semibold)).foregroundStyle(end == nil ? .secondary : .primary), at: CGPoint(x: q.x, y: q.y + r + 7))
        }
        for s in live.states.reversed() where s.started && s.end == nil {
            let q = f(s.pos), r: CGFloat = s.family == live.follow ? 6 : 4.5
            let dot = Path(ellipseIn: CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r))
            c.fill(dot, with: .color(s.family?.color ?? .gray)); c.stroke(dot, with: .color(.white), lineWidth: 1.5)
        }
    }

    @ViewBuilder private func menu(_ s: Spot, _ t: Town) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            switch s {
            case .place(let p):
                Text(t.places[p].name).font(.headline)
                Button("Start here (A)") { live.setTrip(from: p); picked = nil }.disabled(p == live.to || p == live.from)
                Button("Go here (B)") { live.setTrip(to: p); picked = nil }.disabled(p == live.to || p == live.from)
            case .road(let r):
                Text("\(t.places[t.roads[r].a].name) to \(t.places[t.roads[r].b].name)").font(.headline)
                Text("\(t.roads[r].main ? "Main road, 34 mph" : "Side street, 23 mph"), \(miles(t.roads[r].length))").font(.callout).foregroundStyle(.secondary)
                ForEach(RoadEvent.allCases) { e in
                    Toggle(isOn: Binding(get: { live.has(e, r) }, set: { _ in live.toggle(e, r) })) { Label(e.title, systemImage: e.symbol) }.help(e.detail)
                }
                if let n = live.notice { Text(n).font(.caption).frame(maxWidth: 200, alignment: .leading).fixedSize(horizontal: false, vertical: true) }
            }
        }.padding(14)
    }
}

/// The choices the cars were given, and who took which.
struct RouteList: View {
    @EnvironmentObject var live: LiveTrip
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Routes at the start").foregroundStyle(.secondary)
            ForEach(live.options) { o in
                HStack(spacing: 5) {
                    Text("\(miles(o.metres)) · \(minutes(LiveTrip.town.seconds(o.legs, live.events)))").monospacedDigit().strikethrough(LiveTrip.town.blocked(o.legs, live.events))
                    if LiveTrip.town.blocked(o.legs, live.events) { Image(systemName: "nosign").accessibilityLabel("Blocked") }
                    ForEach(Family.allCases.filter { f in live.states.contains { $0.family == f && $0.first == o.legs } }) { f in
                        Image(systemName: f.symbol).foregroundStyle(f.color).accessibilityLabel("Chosen by \(f.title)")
                    }
                }
            }
        }.font(.caption).padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .help("Distance and estimated time of each route, with the networks that chose it")
    }
}

/// Results page: whole trips, which need a network both to steer and to choose its way.
struct TripResults: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var live: LiveTrip
    var body: some View {
        let r = model.tripReports
        Panel {
            Text(headline(r)).font(.title2.weight(.semibold))
            if !r.isEmpty {
                Text("Every network drives the same \(TripTrial.trips) planned trips of each kind, in towns none of them has seen, choosing its own route and steering itself. Half aim for the shortest time and half for the shortest distance. 100 matches the teacher, and a trip with a crash scores 0.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Label("Based on one training run. Another run can change the order.", systemImage: "info.circle").font(.callout)
                ScoreTable(scenarios: TripTrial.kinds, reports: r).padding(.top, 4)
                Divider()
                Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 6) {
                    GridRow { Text("Over all \(TripTrial.kinds.count * TripTrial.trips) trips").gridColumnAlignment(.leading).foregroundStyle(.secondary); ForEach(Family.allCases) { FamilyLabel(family: $0) } }
                    line("Arrived without a crash") { "\($0.clean)" }
                    line("Crashes") { "\($0.crashes)" }
                    line("Changed route on the way") { "\($0.reroutes)" }
                    line("Drove up to a blocked road and turned back") { "\($0.turnedBack)" }
                }.font(.callout)
            } else {
                Text(model.tripTesting ? "Driving the planned trips." : model.busy ? "Results appear here when training finishes." : model.results[.route] == nil ? "Train the networks to see results." : "No driving network fits this device.").foregroundStyle(.secondary)
            }
        }
        Panel {
            HStack { Text("Trips you ran").font(.headline); Spacer(); Button("Open \(Page.navigate.title)") { model.page = .navigate } }
            if live.tally.isEmpty { Text("None yet. Finished trips are counted here until you train again.").foregroundStyle(.secondary) }
            else {
                Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 6) {
                    GridRow { Text("").gridColumnAlignment(.leading); ForEach(Family.allCases) { FamilyLabel(family: $0) } }
                    own("Trips finished") { $0.trips }; own("Arrived without a crash") { $0.clean }; own("Won") { $0.wins }
                }.font(.callout)
            }
        }
    }
    private func line(_ t: String, _ v: @escaping (TripTrial.Tally) -> String) -> some View {
        GridRow { Text(t); ForEach(Family.allCases) { f in Text(model.tripTallies[f].map(v) ?? "No fit").monospacedDigit() } }
    }
    private func own(_ t: String, _ v: @escaping (TripTally) -> Int) -> some View {
        GridRow { Text(t); ForEach(Family.allCases) { f in Text(live.tally[f].map { "\(v($0))" } ?? "–").monospacedDigit() } }
    }
    private func headline(_ r: [FamilyReport]) -> String {
        guard !r.isEmpty else { return "Trips across town" }
        let vs = TripTrial.kinds.compactMap { Verdict.on($0.id, r) }
        if vs[0].onlyFit { return "Only the \(vs[0].leader.title) fits this device" }
        let wins = Family.allCases.map { f in (f, vs.filter { $0.clear && $0.leader == f }.count) }.sorted { $0.1 > $1.1 }
        if wins[0].1 == 0 { return "No clear winner in any of \(vs.count) kinds of trip" }
        if wins[0].1 == wins[1].1 { return "\(wins[0].0.title) and \(wins[1].0.title) each win \(wins[0].1) of \(vs.count) kinds of trip" }
        return "\(wins[0].0.title) wins \(wins[0].1) of \(vs.count) kinds of trip"
    }
}
