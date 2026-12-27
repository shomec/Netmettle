import SwiftUI
import NeuroCore

struct Preset: Identifiable, Hashable {
    let title: String, storage: Int, ram: Int
    var id: String { title }
    var label: String { "\(storage) KB / \(ram) KB" }
    static let all = [
        Preset(title: "Sensor node", storage: 3, ram: 1),
        Preset(title: "Microcontroller", storage: 8, ram: 3),
        Preset(title: "Controller board", storage: 16, ram: 5),
        Preset(title: "Edge module", storage: 32, ram: 8),
        Preset(title: "Roomy", storage: 128, ram: 32),
    ]
}

enum Page: String, CaseIterable, Identifiable {
    case navigate, road, language, results
    var id: String { rawValue }
    var title: String { ["Navigate", "Road tests", "Language", "Results"][Page.allCases.firstIndex(of: self)!] }
    var symbol: String { ["map.fill", "signpost.right.fill", "text.bubble.fill", "trophy.fill"][Page.allCases.firstIndex(of: self)!] }
}

/// Finished training of one task: four networks and the budget they were built for.
struct TaskResult {
    var budget: Budget
    var repeats = 1
    var outcomes: [Family: Outcome]
    var reports: [FamilyReport] { Family.allCases.compactMap { outcomes[$0]?.report } }
}

struct SweepPoint: Identifiable {
    let preset: Preset, reports: [FamilyReport]
    var id: String { preset.id }
}

final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock(); private var on = false
    func set() { lock.lock(); on = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return on }
}

@MainActor
final class AppModel: ObservableObject {
    static let storageSteps = [1, 2, 3, 4, 6, 8, 12, 16, 24, 32, 48, 64, 128]
    static let ramSteps = [1, 2, 3, 4, 5, 6, 8, 12, 16, 24, 32]

    @Published var page: Page = .navigate
    @Published var storageKB = 8
    @Published var ramKB = 3
    @Published var precision: Precision = .int8
    @Published var repeats = 1
    @Published var results: [TaskKind: TaskResult] = [:]
    @Published var training: TaskKind?
    @Published var progress: [Family: Double] = [:]
    @Published var losses: [Family: [Float]] = [:]
    @Published var sweeps: [TaskKind: [SweepPoint]] = [:]
    @Published var sweeping: TaskKind?
    @Published var sweepPrecision: [TaskKind: Precision] = [:]
    @Published var hazardTests: [TaskKind: [Family: HazardStats]] = [:]
    @Published var hazardTesting: TaskKind?
    /// Whole trips, driven by the current driving and route-choice networks together.
    @Published var tripReports: [FamilyReport] = []
    @Published var tripTallies: [Family: TripTrial.Tally] = [:]
    @Published var tripTesting = false
    /// Shown under the window during the demo tour only.
    @Published var caption = ""
    @Published var captionNote = ""
    private var cancel = CancelFlag()
    let live = LiveTrip()
    let road = RoadLive()

    var budget: Budget { Budget(storage: storageKB * 1024, ram: ramKB * 1024, precision: precision) }
    var busy: Bool { training != nil || sweeping != nil || hazardTesting != nil || tripTesting }
    var preset: Preset? { Preset.all.first { $0.storage == storageKB && $0.ram == ramKB } }
    func stale(_ t: TaskKind) -> Bool { results[t].map { $0.budget != budget || $0.repeats != repeats } ?? false }
    var anyStale: Bool { TaskKind.allCases.contains(where: stale) }

    func apply(_ p: Preset) { storageKB = p.storage; ramKB = p.ram }

    func train(_ tasks: [TaskKind] = TaskKind.allCases) {
        guard !busy else { return }
        cancel = CancelFlag()
        let cfg = RunConfig(budget: budget, repeats: repeats)
        training = tasks.first // set before returning, so a second click cannot start another run
        Task {
            for t in tasks {
                training = t; losses = [:]
                progress = Dictionary(uniqueKeysWithValues: Family.allCases.map { ($0, Lab.plan(t, $0, cfg.budget).fits ? 0 : 1) })
                let r = await run(t, cfg, showLoss: true)
                if cancel.isSet { break }
                results[t] = TaskResult(budget: cfg.budget, repeats: cfg.repeats, outcomes: r)
                hazardTests[t] = nil
                if t == .drive || t == .route { live.setNetworks(t, r) }
                if t == .drive { tripReports = []; tripTallies = [:] }
                if t == .road { road.setNetworks(r) }
                if t == .language { live.setListeners(r); road.listeners = r.compactMapValues { $0.models["all"] } }
            }
            training = nil
            if !cancel.isSet { await testTrips() }
        }
    }
    /// Sends every network on the same planned trips.
    private func testTrips() async {
        guard let d = results[.drive]?.outcomes, let c = results[.route]?.outcomes else { return }
        tripTesting = true
        let nets = UncheckedBox(d.compactMapValues { $0.models["all"] }), choosers = UncheckedBox(c.compactMapValues { $0.models["all"] })
        let got = await withTaskGroup(of: (Family, UncheckedBox<(report: FamilyReport, tally: TripTrial.Tally)>).self) { g in
            for f in nets.value.keys { g.addTask { (f, UncheckedBox(TripTrial.report(f, driver: nets.value[f]!, chooser: choosers.value[f]))) } }
            var out: [Family: (report: FamilyReport, tally: TripTrial.Tally)] = [:]
            for await (f, r) in g { out[f] = r.value }
            return out
        }
        tripReports = Family.allCases.compactMap { got[$0]?.report }; tripTallies = got.mapValues(\.tally); tripTesting = false
    }
    func stop() { cancel.set() }
    /// Adds an event on whichever driving page is open. nil is a surprise. Road tests only have sudden hazards.
    func add(_ e: RoadEvent?) {
        if page == .navigate { if let e { live.ahead(e) } else { live.surprise() } }
        else if page == .road, e == nil || e?.sudden != nil { road.drop(e?.sudden) }
    }

    /// Puts the same planned hazards in front of every trained network.
    func testHazards(_ t: TaskKind) {
        guard !busy, let o = results[t]?.outcomes else { return }
        hazardTesting = t
        let nets = UncheckedBox(o.compactMapValues { $0.models["all"] })
        Task {
            let found = await withTaskGroup(of: (Family, HazardStats).self) { g in
                for f in nets.value.keys { g.addTask { (f, HazardTrial.stats(t, nets.value[f])) } }
                var out: [Family: HazardStats] = [:]
                for await (f, s) in g { out[f] = s }
                return out
            }
            hazardTests[t] = found; hazardTesting = nil
        }
    }

    private func run(_ t: TaskKind, _ cfg: RunConfig, showLoss: Bool) async -> [Family: Outcome] {
        let flag = cancel
        return await withTaskGroup(of: (Family, UncheckedBox<Outcome?>).self) { g in
            for f in Family.allCases {
                g.addTask {
                    await withCheckedContinuation { c in
                        DispatchQueue.global(qos: .userInitiated).async {
                            nonisolated(unsafe) var last = Date.distantPast
                            nonisolated(unsafe) var smooth: Float = .nan
                            let o = Lab.run(t, f, cfg, cancel: { flag.isSet }) { p, l in
                                if l.isFinite { smooth = smooth.isFinite ? smooth * 0.8 + l * 0.2 : l }
                                guard showLoss, p >= 1 || Date().timeIntervalSince(last) > 0.08 else { return }
                                last = Date()
                                let s = smooth
                                Task { @MainActor in
                                    self.progress[f] = p
                                    if s.isFinite { self.losses[f, default: []].append(s) }
                                }
                            }
                            c.resume(returning: (f, UncheckedBox(o)))
                        }
                    }
                }
            }
            var out: [Family: Outcome] = [:]
            for await (f, o) in g { if let o = o.value { out[f] = o } }
            return out
        }
    }

    /// Trains all four networks at every preset budget to find where the lead changes.
    func sweep(_ t: TaskKind) {
        guard !busy else { return }
        cancel = CancelFlag(); sweeping = t; sweeps[t] = []; sweepPrecision[t] = precision
        let p = precision, n = repeats
        Task {
            for preset in Preset.all {
                let cfg = RunConfig(budget: Budget(storage: preset.storage * 1024, ram: preset.ram * 1024, precision: p), repeats: n)
                let r = await run(t, cfg, showLoss: false)
                if cancel.isSet { break }
                sweeps[t]?.append(SweepPoint(preset: preset, reports: Family.allCases.compactMap { r[$0]?.report }))
            }
            sweeping = nil
        }
    }
}

struct UncheckedBox<T>: @unchecked Sendable { let value: T; init(_ v: T) { value = v } }
