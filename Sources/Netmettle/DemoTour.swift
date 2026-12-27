import SwiftUI
import NeuroCore

/// The scripted run behind docs/road-tests.mp4. With NETMETTLE_DEMO set, the app trains, then runs every
/// road test once, to its end, on the first attempts it is dealt. It prints when each scene starts and
/// ends, so scripts/make-demo.sh can cut the film.
@MainActor
enum DemoTour {
    static let on = ProcessInfo.processInfo.environment["NETMETTLE_DEMO"] != nil

    static func run(_ m: AppModel) async {
        setvbuf(stdout, nil, _IOLBF, 0)
        func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        guard let w = NSApp.windows.first(where: { $0.isVisible }) else { exit(1) }
        // In front without taking the keyboard. A covered window would stop drawing.
        w.appearance = NSAppearance(named: .aqua); w.level = .floating
        w.setFrame(NSRect(x: 60, y: 60, width: 1200, height: 800 + (w.frame.height - w.contentLayoutRect.height)), display: true); w.orderFrontRegardless()
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Recording the demo")
        defer { ProcessInfo.processInfo.endActivity(awake) }
        let road = m.road
        m.page = .road; m.caption = "Training the networks"
        m.train(); while m.busy { await pause(0.1) }
        let bar = w.frame.height - w.contentLayoutRect.height
        print("WINDOW \(w.windowNumber) \(Int(w.frame.width)) \(Int(w.frame.height)) \(Int(bar))")
        await pause(2.5) // time for the recorder to start

        /// Films until `done`. `speed` is how much faster than life the film plays it.
        func scene(_ name: String, speed: Double, _ done: () -> Bool) async {
            let a = CACurrentMediaTime()
            while !done(), CACurrentMediaTime() - a < 40 { await pause(0.05) }
            await pause(1.6) // long enough to read the results
            let b = CACurrentMediaTime()
            print("SCENE \(name) \(a) \(b) \((b - a) / speed)")
        }
        m.caption = "Four small neural networks take the same eight road tests"
        road.begin(.parked); await pause(0.4); await scene("intro", speed: 1) { road.panes[.gru]!.status.time > 1 }
        for (i, t) in RoadTest.scored.enumerated() {
            m.caption = "\(i + 1) of 8  \(t.title): \(Self.lines[t]!)"; m.captionNote = "Sped up 2.4×"
            road.begin(t); await pause(0.35)
            await scene(t.rawValue, speed: 2) { road.panes.values.allSatisfy { $0.status.result != nil } }
            for f in Family.allCases { let s = road.panes[f]!.status; print("RESULT \(t.rawValue) \(f.title): \(s.result?.rawValue ?? "unfinished") at \(s.time) s") }
        }
        m.page = .results; m.caption = "Results: 40 attempts at each test, scored for every network"; m.captionNote = ""
        await pause(0.8); let from = CACurrentMediaTime(); await scene("results", speed: 1) { CACurrentMediaTime() - from > 3 }
        print("DONE"); await pause(0.5)
        NSApp.terminate(nil)
    }
    private static let lines: [RoadTest: String] = [
        .parked: "steer around it", .pedestrian: "stop and let them cross", .left: "as instructed", .right: "as instructed",
        .closed: "follow the diversion sign", .red: "stop, then go on green", .yellow: "slow down, never cross on red", .green: "go without stopping"]
}

/// The film shows the page itself, without the sidebar, so the cars are large enough to follow.
struct DemoRoot: View {
    @EnvironmentObject var model: AppModel
    var body: some View { if model.page == .results { ResultsView().padding(.top, 14).clipped() } else { RoadTestsView() } }
}

/// The caption strip under the window while the tour runs.
struct DemoCaption: View {
    let text: String, note: String
    var body: some View {
        HStack(spacing: 14) {
            Text("Netmettle").fontWeight(.bold).foregroundStyle(Color(red: 0.55, green: 0.78, blue: 1))
            Text(text).fontWeight(.medium).foregroundStyle(.white).lineLimit(1)
            Spacer(minLength: 0)
            Text(note).foregroundStyle(.white.opacity(0.7))
        }.font(.system(size: 24)).padding(.horizontal, 20).frame(height: 50).frame(maxWidth: .infinity).background(Color(red: 0.08, green: 0.1, blue: 0.14))
    }
}
