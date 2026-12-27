import SwiftUI
import SceneKit
import NeuroCore

private struct PaneView: NSViewRepresentable {
    let pane: RoadPane
    func makeNSView(context: Context) -> SCNView {
        let v = SCNView()
        v.scene = pane.scene; v.pointOfView = pane.camera; v.delegate = pane
        v.isPlaying = true; v.rendersContinuously = true; v.preferredFramesPerSecond = 60; v.antialiasingMode = .multisampling2X
        v.setAccessibilityLabel("Live view of the \(pane.family.title) car")
        return v
    }
    func updateNSView(_ v: SCNView, context: Context) {}
    static func dismantleNSView(_ v: SCNView, coordinator: ()) { v.delegate = nil; v.scene = nil }
}

struct RoadTestsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var road: RoadLive
    @Local private var command = ""

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                tests
                HStack {
                    Text(caption).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                }.padding(.horizontal, 14).padding(.bottom, 8)
                Grid(horizontalSpacing: 2, verticalSpacing: 2) {
                    GridRow { pane(.gru); pane(.lstm) }
                    GridRow { pane(.cnn); pane(.transformer) }
                }.background(Color(nsColor: .separatorColor))
                rates
            }
            if !DemoTour.on { Divider(); NetworkColumn(task: .road) } // the film gives the cars the room
        }
        .toolbar {
            ToolbarItemGroup {
                Button(road.paused ? "Resume" : "Pause", systemImage: road.paused ? "play.fill" : "pause.fill") { road.paused.toggle() }.help(road.paused ? "Resume" : "Pause")
                Button("Next attempt", systemImage: "forward.end.fill") { road.begin(road.test == .straight ? .parked : road.test) }.help("Next attempt")
            }
        }
        .task { while !Task.isCancelled { road.poll(); try? await Task.sleep(for: .milliseconds(100)) } }
    }

    private var caption: String {
        if !road.ready { return model.busy ? "The teacher shows how it is done while the networks learn." : "The teacher is driving. Train the networks to test them." }
        return road.test == .straight ? "Each car follows what its own language network heard." : road.test.detail + "."
    }

    private var tests: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(RoadTest.scored) { t in
                    let on = road.test == t
                    Button { road.begin(t) } label: {
                        Label(t.title, systemImage: t.symbol).font(.subheadline.weight(on ? .semibold : .regular))
                            .padding(.horizontal, 8).padding(.vertical, 6)
                            .background(on ? Color.accentColor.opacity(0.2) : Color.primary.opacity(0.05), in: Capsule()).contentShape(Capsule())
                    }.buttonStyle(.plain).help(t.detail).accessibilityAddTraits(on ? .isSelected : [])
                }
            }.padding(.horizontal, 10).padding(.vertical, 9)
        }
    }

    private func pane(_ f: Family) -> some View {
        let s = road.status[f]
        return ZStack(alignment: .topLeading) {
            if road.racing(f) {
                PaneView(pane: road.panes[f]!)
                HStack(spacing: 10) {
                    if road.ready { FamilyLabel(family: f) } else { Text("Teacher").fontWeight(.semibold) }
                    Text("\(Int((s?.speed ?? 0) * 2.23694)) mph").monospacedDigit().foregroundStyle(.secondary)
                    if let g = s?.signal, let n = [Signal.red: "Red", .yellow: "Yellow", .green: "Green"][g] { Text("\(n) light").foregroundStyle(.secondary) }
                }.font(.callout).padding(.horizontal, 10).padding(.vertical, 6).background(.regularMaterial, in: Capsule()).padding(10)
                VStack(spacing: 6) {
                    Spacer()
                    if let h = road.heard[f] { Text(h).font(.callout).padding(.horizontal, 10).padding(.vertical, 5).background(.regularMaterial, in: Capsule()) }
                    if let h = s?.hazard, h.text != nil { HazardLabel(status: h).font(.callout).padding(.horizontal, 10).padding(.vertical, 5).background(.regularMaterial, in: Capsule()) }
                    if let r = s?.result {
                        Label(ending(r, s?.exitWay), systemImage: r == .passed ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .font(.headline).foregroundStyle(.white).padding(.horizontal, 14).padding(.vertical, 8)
                            .background(r == .passed ? Color(light: 0x1b7f3b, dark: 0x1b7f3b) : Color(light: 0xb3261e, dark: 0xb3261e), in: Capsule())
                    }
                }.padding(.bottom, 12).frame(maxWidth: .infinity)
            } else {
                VStack(spacing: 6) { FamilyLabel(family: f); Text("Does not fit this device").foregroundStyle(.secondary) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .windowBackgroundColor))
            }
        }
    }
    private func ending(_ r: RoadResult, _ way: Float?) -> String {
        guard road.test == .straight, r == .passed, let way else { return r.rawValue }
        return way < 0 ? "Turned left" : way > 0 ? "Turned right" : "Went straight on"
    }

    /// Measured success rates for the selected test, with the live count beside them.
    private var rates: some View {
        VStack(alignment: .leading, spacing: 10) {
            HazardBar(drop: road.drop)
            HStack(alignment: .top, spacing: 14) {
                ForEach(Family.allCases) { f in rate(f) }
            }
            HStack(spacing: 10) {
                Image(systemName: "text.bubble").foregroundStyle(.secondary)
                TextField("Give a direction, such as “turn left at the intersection”", text: $command).textFieldStyle(.roundedBorder).onSubmit(send)
                Button("Send", action: send).disabled(command.trimmingCharacters(in: .whitespaces).isEmpty)
            }.disabled(!road.ready || road.listeners.isEmpty)
        }.padding(14).background(Color(nsColor: .windowBackgroundColor))
    }
    private func rate(_ f: Family) -> some View {
        let r = model.results[.road]?.outcomes[f]?.report, x = r?.score(road.test.rawValue), live = road.tally[road.test]?[f]
        return VStack(alignment: .leading, spacing: 3) {
            FamilyLabel(family: f).font(.callout)
            Text(x.map { "\(Int($0.rounded()))%" } ?? (r?.fits == false ? "No fit" : "–")).font(.title2.weight(.semibold).monospacedDigit())
            Text(x != nil ? "of \(r!.samples[road.test.rawValue]!.count) test attempts" : " ").font(.caption).foregroundStyle(.secondary)
            Text(live.map { "Watched here: \($0.passed) of \($0.tried)" } ?? " ").font(.caption).foregroundStyle(.secondary)
            Text(road.status[f]?.hazard.total ?? " ").font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
    private func send() {
        guard !command.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        road.say(command); command = ""
    }
}

/// Why attempts failed, for the Results page.
struct FailureTable: View {
    let reports: [FamilyReport]
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
            GridRow { Text("Reason"); ForEach(reports.filter(\.fits), id: \.family) { FamilyLabel(family: $0.family).gridColumnAlignment(.trailing) } }.font(.callout)
            ForEach(RoadResult.allCases.filter { k in k != .passed && reports.contains { count($0, k) > 0 } }, id: \.self) { k in
                Divider().gridCellUnsizedAxes(.horizontal)
                GridRow { Text(k.rawValue); ForEach(reports.filter(\.fits), id: \.family) { Text("\(count($0, k))").monospacedDigit() } }
            }
        }
    }
    private func count(_ r: FamilyReport, _ k: RoadResult) -> Int { r.endings.values.reduce(0) { $0 + ($1[k] ?? 0) } }
}
