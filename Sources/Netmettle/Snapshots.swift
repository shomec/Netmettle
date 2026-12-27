import SwiftUI
import SceneKit
import NeuroCore

/// Visual self-test: with NETMETTLE_SNAPSHOTS=<folder> set, trains, saves a picture of
/// every page, every weather and every road event, then quits.
@MainActor
enum Snapshots {
    static func run(_ m: AppModel, _ dir: String) async {
        setvbuf(stdout, nil, _IOLBF, 0)
        let out = URL(fileURLWithPath: dir)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func save(_ i: NSImage, _ n: String) {
            guard let t = i.tiffRepresentation, let b = NSBitmapImageRep(data: t), let d = b.representation(using: .png, properties: [:]) else { return }
            try? d.write(to: out.appendingPathComponent(n + ".png"))
        }
        func window(_ n: String) {
            guard let v = NSApp.windows.first(where: { $0.isVisible })?.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: r)
            let i = NSImage(size: v.bounds.size); i.addRepresentation(r); save(i, n)
        }
        let r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        r.scene = m.live.scene; r.pointOfView = m.live.cameraNode; r.delegate = m.live
        func scene(_ n: String) { save(r.snapshot(atTime: CACurrentMediaTime(), with: CGSize(width: 1280, height: 760), antialiasingMode: .multisampling4X), n) }
        await pause(1.5); window("ui-training-before")
        // Real mouse clicks down the sidebar: every page must open.
        if let w = NSApp.windows.first(where: { $0.isVisible }) {
            var opened: [Page] = []
            for y in stride(from: 20.0, to: 230, by: 6) {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: 90, y: w.frame.height - y - 20), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) { NSApp.postEvent(e, atStart: false) }
                }
                await pause(0.12)
                if opened.last != m.page { opened.append(m.page) }
            }
            print("Pages opened by clicking: \(opened.map(\.title).joined(separator: ", "))")
            guard Set(opened) == Set(Page.allCases) else { print("FAIL: a page did not open when clicked"); exit(1) }
            m.page = .navigate
        }
        let began = Date()
        m.train(); await pause(1); window("ui-training")
        while m.busy { await pause(0.3) }
        print("Training and planned trips took \(Int(Date().timeIntervalSince(began))) s")
        let live = m.live
        func fail(_ t: String) -> Never { print("FAIL: \(t)"); exit(1) }
        func finish(_ name: String) async {
            for _ in 0..<70 where live.running { live.fastForward(5); await pause(0.03) }
            await pause(0.3)
            for s in live.states { print("Trip \(name): \(s.family?.title ?? "teacher"): \(s.end.map { "\($0)" } ?? "still driving"), \(minutes(s.clock)), \(miles(s.distance)), \(s.crashes) crashes, \(s.reroutes) route changes, \(s.turnedBack) turned back, \(s.tolls) tolls") }
            guard live.states.count == 4, live.states.allSatisfy({ $0.end != nil }) else { fail("a trip did not finish") }
        }
        m.page = .navigate; live.paused = true
        guard m.tripReports.count == 4 else { fail("planned trips were not driven") }
        for c in LiveTrip.weathers { live.setWeather(c); live.start(); live.fastForward(12); await pause(0.5); scene("scene-\(c.id)") }
        // Rapid switching while rendering: this deadlocked once.
        live.paused = false
        for i in 0..<60 { live.setWeather(LiveTrip.weathers[i % LiveTrip.weathers.count]); live.setTrip(from: i % 5, to: 10 + i % 7); await pause(0.03) }
        live.paused = true; live.setWeather(Condition.all[0])
        for (n, g) in TripGoal.allCases.enumerated() { live.setTrip(from: 1, to: 13, goal: g); live.start(); live.fastForward(15); await pause(0.4); if n == 0 { window("ui-trip") }; await finish(g.title.lowercased()) }
        window("ui-trip-over")
        for c in CameraMode.allCases { live.start(); live.camera = c; live.fastForward(9); await pause(0.4); scene("camera-\(c.rawValue)") }
        live.camera = .chase
        // Every event, added on the fly. Each is then seen from the followed car.
        for e in RoadEvent.allCases {
            live.clearEvents(); live.setTrip(from: 1, to: 13, goal: .distance); live.start(); live.fastForward(5); await pause(0.3)
            live.ahead(e); await pause(0.2)
            guard e.sudden != nil || !live.events.isEmpty else { fail("\(e.title) was not added: \(live.notice ?? "")") }
            if e.sudden != nil { live.fastForward(0.8) } else { live.fastForward(0.1) }
            await pause(0.4); if e.sudden != nil { scene("event-\(e.rawValue)") }; window("ui-event-\(e.rawValue)")
            await finish(e.title.lowercased())
            if e.blocks, live.states.contains(where: { $0.reroutes + $0.turnedBack == 0 }) { fail("a car ignored the \(e.title.lowercased())") }
        }
        // A jam on the way matters for time and not for distance.
        for g in TripGoal.allCases {
            live.clearEvents(); live.setTrip(from: 1, to: 13, goal: g); live.start(); live.fastForward(1.6); await pause(0.3)
            live.ahead(.traffic); await finish("jam ahead, \(g.title.lowercased())")
            let moved = live.states.filter { $0.reroutes > 0 }.count
            if g == .time ? moved == 0 : moved == 4 { fail("\(moved) cars changed route for a jam, aiming for \(g.title.lowercased())") }
        }
        // Everything again, on the road the followed car is already on. A block there means stopping and turning round.
        for e in RoadEvent.allCases where e.sudden == nil {
            live.clearEvents(); live.setTrip(from: 1, to: 13, goal: .time); live.start(); live.fastForward(3.4); await pause(0.4)
            if let r = live.states.first(where: { $0.family == .gru })?.route.first { live.toggle(e, r.road) }
            live.fastForward(e == .traffic ? 4 : 2.2); await pause(0.4); scene("event-\(e.rawValue)"); await finish("\(e.title.lowercased()) right in front")
            if e.blocks, !live.states.contains(where: { $0.turnedBack > 0 }) { fail("no car had to turn back") }
        }
        // The last way in may not be shut.
        live.clearEvents(); await pause(0.2)
        for r in LiveTrip.town.roads where r.a == 13 || r.b == 13 { live.toggle(.closure, r.id) }
        guard live.notice != nil, LiveTrip.town.connected(1, 13, events: live.events) else { fail("the destination was cut off") }
        live.clearEvents(); live.setWeather(Condition.named("night"))
        for e in [RoadEvent.traffic, .toll] { live.start(); live.ahead(e); await pause(0.2) }
        live.start(); live.fastForward(16); await pause(0.4); scene("night-trip"); window("ui-night")
        live.clearEvents(); live.setWeather(Condition.all[0]); live.start(); live.fastForward(9); live.say("stop the car"); live.fastForward(4); await pause(0.6)
        print("After “stop the car”:", live.states.map { "\($0.family!.title) \(Int($0.speed * 2.23694)) mph" }.joined(separator: ", "))
        // Results must show trips.
        do {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
            let v = NSHostingView(rootView: VStack { TripResults(live: live) }.environmentObject(m).padding(16).fixedSize(horizontal: false, vertical: true).background(Color(nsColor: .windowBackgroundColor)))
            v.sizingOptions = []; w.contentView = v; await pause(0.5)
            if let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: r); let i = NSImage(size: v.bounds.size); i.addRepresentation(r); save(i, "ui-results-trips") }
        }
        for p in Page.allCases { m.page = p; await pause(1.8); window("ui-\(p.rawValue)") }
        m.page = .road
        for t in RoadTest.scored {
            m.road.begin(t); await pause(0.2)
            for f in [Family.gru, .transformer] {
                let p = m.road.panes[f]!; p.fastForward(t == .parked ? 4.2 : t == .pedestrian ? 5 : t == .closed || t == .left || t == .right ? 8.3 : 7)
                let q = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil); q.scene = p.scene; q.pointOfView = p.camera; q.delegate = p
                await pause(0.5); save(q.snapshot(atTime: CACurrentMediaTime(), with: CGSize(width: 1280, height: 760), antialiasingMode: .multisampling4X), "road-\(t.rawValue)-\(f.rawValue)")
            }
        }
        for (n, k) in HazardKind.allCases.enumerated() {
            m.road.begin(.straight); m.road.drop(k)
            let p = m.road.panes[.gru]!; for f in Family.allCases { m.road.panes[f]!.fastForward(k == .crates ? 2.2 : 2.6) }
            let q = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil); q.scene = p.scene; q.pointOfView = p.camera; q.delegate = p
            await pause(0.3); save(q.snapshot(atTime: CACurrentMediaTime(), with: CGSize(width: 1280, height: 760), antialiasingMode: .multisampling4X), "hazard-road-\(k.rawValue)")
            if n == 0 { window("ui-hazard-road") }
            for f in Family.allCases { m.road.panes[f]!.fastForward(60); let h = m.road.panes[f]!.status.hazard; print("Road hazard \(k.rawValue): \(f.title): \(h.handled)/\(h.faced), \(h.text ?? "-")") }
        }
        // The Results page must show what was just met live, and the standard test must run.
        for t in [TaskKind.drive, .road] { m.testHazards(t); while m.busy { await pause(0.2) } }
        for (t, name) in [(TaskKind.drive, "drive"), (.road, "road")] {
            guard let s = m.hazardTests[t], s.count == Family.allCases.count, s.values.allSatisfy({ $0.faced() > 100 }) else { print("FAIL: hazard test incomplete"); exit(1) }
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 620), styleMask: .borderless, backing: .buffered, defer: false)
            let v = NSHostingView(rootView: HazardResults(live: m.live, road: m.road, task: t).environmentObject(m).padding(16).background(Color(nsColor: .windowBackgroundColor)))
            w.contentView = v; await pause(0.5)
            if let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: r); let i = NSImage(size: v.bounds.size); i.addRepresentation(r); save(i, "ui-results-hazards-\(name)") }
        }
        m.road.begin(.green)
        await pause(9); window("ui-road-live")
        m.road.say("do not turn left turn right at the intersection"); await pause(2); window("ui-road-command")
        print("Commands heard:", Family.allCases.map { "\($0.title): \(m.road.heard[$0] ?? "-")" }.joined(separator: "; "))
        m.page = .results; await pause(0.5)
        m.sweep(.drive); while m.busy { await pause(0.3) }
        await pause(0.8); window("ui-results-sweep")
        m.apply(Preset.all[0]); await pause(0.4); window("ui-limits-changed")
        m.train(); await pause(0.2); m.stop(); while m.busy { await pause(0.1) }
        guard m.anyStale else { print("FAIL: stopping kept no earlier results"); exit(1) }
        m.train(); while m.busy { await pause(0.3) }
        m.page = .results; await pause(0.8); window("ui-results-smallest")
        m.page = .navigate; await pause(1); window("ui-drive-smallest")
        NSApp.terminate(nil)
    }
}
