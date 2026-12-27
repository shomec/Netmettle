import SwiftUI
import Charts
import NeuroCore

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { a in
            let h = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255, alpha: 1)
        })
    }
}
extension Family {
    var color: Color { [Color(light: 0x257de0, dark: 0x338ced), Color(light: 0xf47230, dark: 0xe76624), Color(light: 0x00b894, dark: 0x00a888), Color(light: 0xf2a600, dark: 0xd28e05)][index] }
    /// Shape and dash repeat what the colour says, because no four hues are safe for every kind of colour blindness.
    var symbol: String { ["circle.fill", "square.fill", "triangle.fill", "diamond.fill"][index] }
    var mark: BasicChartSymbolShape { [.circle, .square, .triangle, .diamond][index] }
    var line: StrokeStyle { StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: [[], [7, 4], [2, 4], [10, 4, 2, 4]][index]) }
}
func bytes(_ n: Int) -> String { n < 1024 ? "\(n) B" : String(format: "%.1f KB", Double(n) / 1024) }
func score(_ v: Double) -> String { String(format: "%.1f", v) }

struct FamilyLabel: View {
    let family: Family
    var body: some View {
        HStack(spacing: 6) { Image(systemName: family.symbol).font(.system(size: 10)).foregroundStyle(family.color).frame(width: 12).accessibilityHidden(true); Text(family.title).fontWeight(.semibold) }
    }
}

struct Panel<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Right-hand column shared by the tasks: what was built and what it costs.
struct NetworkColumn: View {
    @EnvironmentObject var model: AppModel
    let task: TaskKind
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Networks").font(.headline)
                ForEach(Family.allCases) { f in card(f); if f != .transformer { Divider() } }
                if let r = model.results[task] {
                    Text("Built for \(bytes(r.budget.storage)) storage and \(bytes(r.budget.ram)) memory at \(r.budget.precision.title). Speed is measured on this Mac.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(16)
        }
        .frame(width: 262).background(Color(nsColor: .windowBackgroundColor))
    }
    @ViewBuilder private func card(_ f: Family) -> some View {
        let training = model.training == task
        let r = training ? nil : model.results[task]?.outcomes[f]?.report
        let plan = r ?? Lab.plan(task, f, model.budget)
        let b = r == nil ? model.budget : model.results[task]!.budget
        VStack(alignment: .leading, spacing: 8) {
            FamilyLabel(family: f)
            if plan.fits {
                Text("\(plan.layout)\n\(plan.params.formatted()) weights").font(.callout).foregroundStyle(.secondary)
            } else {
                Label("Does not fit. The smallest one needs \(bytes(plan.footprint.weightBytes)) storage and \(bytes(plan.footprint.workingBytes)) memory.", systemImage: "xmark.circle")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if plan.fits, plan.heldBackByMemory {
                Label("Working memory keeps this network small. Raise it for a fairer comparison.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            meter("Storage", plan.footprint.weightBytes, b.storage, f)
            meter("Memory", plan.footprint.workingBytes, b.ram, f)
            if training, plan.fits {
                ProgressView(value: model.progress[f] ?? 0).tint(f.color).controlSize(.small)
                Sparkline(values: model.losses[f] ?? [], color: f.color).frame(height: 34)
                    .accessibilityLabel("\(f.title) training error")
            } else if let r, r.fits {
                Text("\(String(format: "%.1f", r.microseconds)) µs per decision, trained in \(String(format: "%.1f", r.trainSeconds)) s").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private func meter(_ t: String, _ used: Int, _ cap: Int, _ f: Family) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack { Text(t); Spacer(); Text("\(bytes(used)) of \(bytes(cap))").monospacedDigit() }.font(.caption)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(used > cap ? Color.secondary : f.color).frame(width: max(4, g.size.width * min(1, Double(used) / Double(cap))))
                }
            }.frame(height: 5)
        }.accessibilityElement(children: .combine)
    }
}

/// Training error on a log scale.
struct Sparkline: View {
    let values: [Float], color: Color
    var body: some View {
        GeometryReader { g in
            Path { p in
                guard values.count > 1 else { return }
                let v = values.map { log(max($0, 1e-5)) }, lo = v.min()!, hi = max(v.max()!, lo + 0.1)
                for (i, y) in v.enumerated() {
                    let q = CGPoint(x: g.size.width * Double(i) / Double(v.count - 1), y: 2 + (g.size.height - 4) * Double((hi - y) / (hi - lo)))
                    if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
                }
            }.stroke(color, style: .init(lineWidth: 2, lineJoin: .round))
        }
    }
}

/// Scenario rows × networks, with the winner named on each row.
struct ScoreTable: View {
    let scenarios: [Scenario], reports: [FamilyReport]
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 0) {
            GridRow {
                Text("Condition").gridColumnAlignment(.leading)
                ForEach(Family.allCases) { f in FamilyLabel(family: f).gridColumnAlignment(.trailing) }
                Text("Result").gridColumnAlignment(.leading)
            }.font(.callout).padding(.vertical, 7)
            ForEach(scenarios) { s in
                let v = Verdict.on(s.id, reports)
                Divider().gridCellUnsizedAxes(.horizontal)
                GridRow {
                    Label(s.title, systemImage: s.symbol).help(s.detail)
                    ForEach(Family.allCases) { f in
                        let r = reports.first { $0.family == f }, x = r?.score(s.id), lead = v?.leader == f && v?.clear == true
                        Text(x.map(score) ?? "No fit").monospacedDigit().fontWeight(lead ? .bold : .regular)
                            .foregroundStyle(x == nil ? .secondary : .primary)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(lead ? f.color.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 5))
                    }
                    Text(outcome(v)).foregroundStyle(v?.clear == true ? .primary : .secondary)
                }.padding(.vertical, 5)
            }
        }
    }
    private func outcome(_ v: Verdict?) -> String {
        guard let v else { return "Nothing fits" }
        return v.onlyFit ? "\(v.leader.title), the only fit" : v.clear ? "\(v.leader.title) by \(score(v.margin))" : "Too close to call"
    }
}

struct NotTrained: View {
    @EnvironmentObject var model: AppModel
    let task: TaskKind
    var body: some View {
        Panel {
            Text(model.busy ? "Results appear here when training finishes." : "Train the networks to see results.").foregroundStyle(.secondary)
        }
    }
}
