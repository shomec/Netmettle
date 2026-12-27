import SwiftUI
import NeuroCore

@main
struct NetmettleApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("Netmettle", id: "main") {
            Group {
                if DemoTour.on { VStack(spacing: 0) { DemoRoot(); DemoCaption(text: model.caption, note: model.captionNote) }.environment(\.controlActiveState, .key) } else { RootView() }
            }.environmentObject(model).environmentObject(model.live).environmentObject(model.road)
                .frame(minWidth: 1120, minHeight: 720)
                .task {
                    if let dir = ProcessInfo.processInfo.environment["NETMETTLE_SNAPSHOTS"] { await Snapshots.run(model, dir) }
                    else if DemoTour.on { await DemoTour.run(model) }
                    else if model.results.isEmpty { model.train() }
                }
        }
        .defaultSize(width: 1440, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(before: .sidebar) {
                ForEach(Array(Page.allCases.enumerated()), id: \.element) { i, p in
                    Button(p.title) { model.page = p }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
                }
                Divider()
            }
            CommandMenu("Networks") {
                Button("Train All Networks") { model.train() }.keyboardShortcut("r").disabled(model.busy)
                Button("Stop Training") { model.stop() }.keyboardShortcut(".").disabled(!model.busy || model.hazardTesting != nil || model.tripTesting)
            }
            CommandMenu("Hazards") {
                ForEach(Array((RoadEvent.allCases.filter { $0.sudden != nil } + RoadEvent.allCases.filter { $0.sudden == nil }).enumerated()), id: \.element) { i, e in
                    Button(e.title) { model.add(e) }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: [.command, .option])
                        .disabled(!(model.page == .navigate || model.page == .road && e.sudden != nil))
                }
                Button("Surprise") { model.add(nil) }.keyboardShortcut("0", modifiers: [.command, .option]).disabled(model.page != .navigate && model.page != .road)
            }
            CommandMenu("Trip") {
                Button("Start or Restart") { model.live.start() }.keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Swap A and B") { model.live.swapEnds() }
                Button("Clear All Hazards") { model.live.clearEvents() }
            }
        }
    }
    final class Delegate: NSObject, NSApplicationDelegate {
        func applicationDidFinishLaunching(_ n: Notification) { NSApp.setActivationPolicy(.regular)
            if ProcessInfo.processInfo.environment["NETMETTLE_SNAPSHOTS"] == nil, !DemoTour.on { NSApp.activate() } }
        func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                VStack(spacing: 2) { ForEach(Page.allCases) { p in pageButton(p) } }.padding(10)
                Divider()
                ScrollView { HardwarePanel().padding(16) }
                Divider()
                TrainBar().padding(16)
            }
            .navigationSplitViewColumnWidth(min: 250, ideal: 265, max: 320)
        } detail: {
            Group {
                switch model.page {
                case .navigate: NavigateView()
                case .road: RoadTestsView()
                case .language: LanguageView()
                case .results: ResultsView()
                }
            }
            .navigationTitle(model.page.title)
        }
    }
}

extension RootView {
    private func pageButton(_ p: Page) -> some View {
        let on = model.page == p
        return Button { model.page = p } label: {
            Label(p.title, systemImage: p.symbol).font(.title3.weight(on ? .semibold : .regular))
                .foregroundStyle(on ? Color.white : .primary)
                .padding(.horizontal, 10).padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading)
                .background(on ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct HardwarePanel: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Device limits").font(.headline)
            Picker("Device", selection: Binding(get: { model.preset }, set: { if let p = $0 { model.apply(p) } })) {
                ForEach(Preset.all) { Text($0.title).tag($0 as Preset?) }
                if model.preset == nil { Text("Custom").tag(nil as Preset?) }
            }
            step("Storage for weights", $model.storageKB, AppModel.storageSteps)
            step("Working memory", $model.ramKB, AppModel.ramSteps)
            VStack(alignment: .leading, spacing: 6) {
                Text("Weight precision").font(.callout)
                Picker("Weight precision", selection: $model.precision) { ForEach(Precision.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden()
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Training runs to average").font(.callout)
                Picker("Training runs to average", selection: $model.repeats) { Text("1, quick").tag(1); Text("3, steadier").tag(3) }
                    .pickerStyle(.segmented).labelsHidden()
            }
            Text("Each network is made as large as these limits allow, up to 64 units wide.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .disabled(model.busy)
    }
    private func step(_ title: String, _ v: Binding<Int>, _ steps: [Int]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack { Text(title).font(.callout); Spacer(); Text("\(v.wrappedValue) KB").font(.callout.monospacedDigit().weight(.medium)) }
            Slider(value: Binding(get: { Double(steps.firstIndex(of: v.wrappedValue) ?? 0) }, set: { v.wrappedValue = steps[Int($0.rounded())] }), in: 0...Double(steps.count - 1))
                .controlSize(.small).accessibilityLabel(title).accessibilityValue("\(v.wrappedValue) kilobytes")
        }
    }
}

struct TrainBar: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let t = model.training {
                let p = Family.allCases.reduce(0) { $0 + (model.progress[$1] ?? 0) } / Double(Family.allCases.count)
                ProgressView(value: p) { Text("Training: \(t.title.lowercased())").font(.callout) }
            } else if model.sweeping != nil {
                ProgressView().controlSize(.small)
                Text("Comparing budgets").font(.callout)
            } else if model.hazardTesting != nil {
                ProgressView().controlSize(.small)
                Text("Testing sudden hazards").font(.callout)
            } else if model.tripTesting {
                ProgressView().controlSize(.small)
                Text("Driving the planned trips").font(.callout)
            } else if model.anyStale {
                Label("Settings changed. Train again to apply them.", systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.secondary)
            }
            if model.busy, model.hazardTesting == nil, !model.tripTesting {
                Button { model.stop() } label: { Text("Stop").frame(maxWidth: .infinity) }.controlSize(.large)
            } else {
                Button { model.train() } label: { Text("Train networks").frame(maxWidth: .infinity) }.controlSize(.large).buttonStyle(.borderedProminent).disabled(model.busy)
            }
        }
    }
}
