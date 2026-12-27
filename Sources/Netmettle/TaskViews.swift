import SwiftUI
import Charts
import NeuroCore

// MARK: - Language

struct LanguageView: View {
    @EnvironmentObject var model: AppModel
    @Local private var text = "do not go left go right"
    @Local private var seed = 1

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Panel {
                        Text("Give a driving command").font(.headline)
                        TextField("Command", text: $text).textFieldStyle(.roundedBorder).controlSize(.large)
                        HStack {
                            Text("Try").foregroundStyle(.secondary)
                            ForEach(Language.conditions, id: \.id) { c in
                                Button(c.title) { seed += 1; text = Language.example(c.id, seed: seed * 7) }.help(c.detail)
                            }
                        }
                        let unknown = Language.unknownWords(text)
                        if !unknown.isEmpty {
                            Label("Not in the 100-odd word vocabulary: \(unknown.joined(separator: ", "))", systemImage: "questionmark.circle").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    if let r = model.results[.language] {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 330), spacing: 12, alignment: .top)], spacing: 12) { ForEach(Family.allCases) { f in reading(f, r.outcomes[f]?.models["all"]) } }
                        Panel {
                            Text("Commands understood").font(.headline)
                            Text("Percent correct on 720 newly generated sentences per condition. “New wording” uses only phrases kept out of training; the others mostly recombine familiar ones.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            ScoreTable(scenarios: Lab.scenarios(.language), reports: r.reports)
                        }
                    } else { NotTrained(task: .language) }
                }.padding(20)
            }
            Divider()
            NetworkColumn(task: .language)
        }
    }
    private func reading(_ f: Family, _ m: SeqModel?) -> some View {
        Panel {
            FamilyLabel(family: f)
            if let m {
                let p = Language.classify(text, m), best = p.firstIndex(of: p.max()!)!
                Text(Intent(rawValue: best)!.title).font(.title2.weight(.semibold))
                ForEach(Intent.allCases, id: \.rawValue) { i in
                    HStack(spacing: 8) {
                        Text(i.title).font(.caption).frame(width: 92, alignment: .leading).foregroundStyle(i.rawValue == best ? .primary : .secondary)
                        GeometryReader { g in Capsule().fill(f.color.opacity(i.rawValue == best ? 1 : 0.45)).frame(width: max(2, g.size.width * Double(p[i.rawValue]))) }.frame(height: 6)
                        Text("\(Int((p[i.rawValue] * 100).rounded()))%").font(.caption.monospacedDigit()).frame(width: 36, alignment: .trailing)
                    }.accessibilityElement(children: .combine)
                }
            } else { Text("Does not fit this device").foregroundStyle(.secondary) }
        }
    }
}

// MARK: - Results

struct ResultsView: View {
    @EnvironmentObject var model: AppModel
    /// nil shows whole trips.
    @Local private var tab: TaskKind? = DemoTour.on ? .road : nil
    private var task: TaskKind { tab ?? .drive }
    @Local private var scenario = "average"
    @Local private var hover: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Task", selection: $tab) { Text("Trips").tag(nil as TaskKind?); ForEach(TaskKind.allCases) { Text($0.title).tag($0 as TaskKind?) } }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 560)
                if tab == nil { TripResults(live: model.live) }
                else if let r = model.results[task] {
                    Panel {
                        Text(headline(r)).font(.title2.weight(.semibold))
                        if r.repeats == 1 {
                            Label("Provisional: based on one training run. Another run can change the winner. Choose three runs for a steadier answer.", systemImage: "info.circle")
                                .font(.callout).fixedSize(horizontal: false, vertical: true)
                        }
                        Text("\(bytes(r.budget.storage)) storage, \(bytes(r.budget.ram)) working memory, \(r.budget.precision.title) weights. \(meaning)").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        ScoreTable(scenarios: Lab.scenarios(task), reports: r.reports).padding(.top, 4)
                    }
                    if task == .road {
                        Panel {
                            Text("Why attempts failed").font(.headline)
                            Text("Number of failed attempts across all eight tests.").font(.callout).foregroundStyle(.secondary)
                            FailureTable(reports: r.reports)
                        }
                    }
                    if task == .drive || task == .road { HazardResults(live: model.live, road: model.road, task: task) }
                } else { NotTrained(task: task) }
                if tab != nil { sweep }
                Panel {
                    Text("How a winner is decided").font(.headline)
                    Text("""
                    Every network gets the same training examples and steps, and is corrected at the same moments. Learning rates came from the same search for all four, on practice roads and phrases that are not in the tests. Working memory is counted by one rule: the least that still gives exactly the same answer. Weights are then rounded to the chosen precision and tested on the same trips, roads, attempts or sentences.

                    A network wins only when its lead is at least twice the standard error across those tests. Otherwise the result is too close to call.

                    A different random start can move a score by several points. Choose three training runs to average that out.
                    """).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(20).frame(maxWidth: 1000, alignment: .leading).frame(maxWidth: .infinity)
        }
        .onChange(of: tab) { scenario = "average" }
    }
    private var meaning: String {
        switch task {
        case .drive: return "The score is road covered in 60 seconds as a percentage of the teacher, over six test roads. A crash costs three seconds."
        case .route: return "The score is the percentage of 240 choices per training run that were within 2% of the best route. The towns are not used in training."
        case .road: return "The score is the percentage of 40 attempts passed per training run. Every network faces the same attempts."
        case .language: return "The score is the percentage of newly generated sentences understood."
        }
    }
    private func headline(_ r: TaskResult) -> String {
        let vs = Lab.scenarios(task).compactMap { Verdict.on($0.id, r.reports) }
        guard let first = vs.first else { return "No network fits this device" }
        if first.onlyFit { return "Only the \(first.leader.title) fits this device" }
        let wins = Family.allCases.map { f in (f, vs.filter { $0.clear && $0.leader == f }.count) }.sorted { $0.1 > $1.1 }
        if wins[0].1 == 0 { return "No clear winner in any of \(vs.count) conditions" }
        if wins[0].1 == wins[1].1 { return "\(wins[0].0.title) and \(wins[1].0.title) each win \(wins[0].1) of \(vs.count) conditions" }
        return "\(wins[0].0.title) wins \(wins[0].1) of \(vs.count) conditions"
    }

    // Average score against budget.
    private func value(_ p: SweepPoint, _ f: Family) -> Double? {
        guard let r = p.reports.first(where: { $0.family == f }), r.fits else { return nil }
        if scenario != "average" { return r.score(scenario) }
        let v = Lab.scenarios(task).compactMap { r.score($0.id) }
        return v.reduce(0, +) / Double(max(1, v.count))
    }
    private var sweep: some View {
        Panel {
            HStack {
                Text("Score against device size").font(.headline); Spacer()
                Picker("Condition", selection: $scenario) {
                    Text("Average of all conditions").tag("average")
                    ForEach(Lab.scenarios(task)) { Text($0.title).tag($0.id) }
                }.frame(maxWidth: 300)
                Button(model.sweeps[task]?.isEmpty == false ? "Run again" : "Compare five devices") { model.sweep(task) }.disabled(model.busy)
            }
            let pts = model.sweeps[task] ?? []
            if pts.isEmpty {
                Text(model.sweeping == task ? "Training four networks for the first device." : "Trains all four networks for five devices, from 3 KB to 128 KB of storage, to show where the lead changes.").foregroundStyle(.secondary)
            } else {
                Text("\(task.scoreName). Storage and working memory grow together. \((model.sweepPrecision[task] ?? .int8).title) weights.").font(.callout).foregroundStyle(.secondary)
                Chart {
                    ForEach(Family.allCases) { f in
                        ForEach(pts) { p in
                            if let y = value(p, f) {
                                LineMark(x: .value("Device", p.preset.label), y: .value("Score", y), series: .value("Network", f.title)).foregroundStyle(f.color).lineStyle(f.line)
                                PointMark(x: .value("Device", p.preset.label), y: .value("Score", y)).foregroundStyle(f.color).symbol(f.mark).symbolSize(75)
                            }
                        }
                    }
                    if let h = hover, let p = pts.first(where: { $0.preset.label == h }) {
                        RuleMark(x: .value("Device", h)).foregroundStyle(.secondary.opacity(0.5)).lineStyle(.init(lineWidth: 1))
                            .annotation(position: .trailing, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(p.preset.title).foregroundStyle(.secondary)
                                    ForEach(Family.allCases) { f in HStack { FamilyLabel(family: f); Spacer(minLength: 10); Text(value(p, f).map(score) ?? "No fit").monospacedDigit() } }
                                }.font(.caption).fixedSize().padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                            }
                    }
                }
                .chartXScale(domain: Preset.all.map(\.label))
                .chartXAxisLabel("Storage / working memory").chartYAxis { AxisMarks(position: .leading) }
                .chartOverlay { proxy in
                    GeometryReader { g in
                        Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { ph in
                            guard case .active(let q) = ph, let a = proxy.plotFrame else { hover = nil; return }
                            hover = proxy.value(atX: q.x - g[a].origin.x, as: String.self)
                        }
                    }
                }
                .frame(height: 280)
                HStack(spacing: 16) { ForEach(Family.allCases) { FamilyLabel(family: $0) } }.font(.callout)
                Grid(alignment: .trailing, horizontalSpacing: 20, verticalSpacing: 5) {
                    GridRow { Text("Device").gridColumnAlignment(.leading); ForEach(Family.allCases) { Text($0.title) } }.foregroundStyle(.secondary)
                    ForEach(pts) { p in GridRow { Text("\(p.preset.title), \(p.preset.label)"); ForEach(Family.allCases) { f in Text(value(p, f).map(score) ?? "No fit").monospacedDigit() } } }
                }.font(.callout)
            }
        }
    }
}
