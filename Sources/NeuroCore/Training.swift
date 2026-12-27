import Foundation

/// Rows in time order, split into segments. Every row carries its own target.
/// Each segment opens with its first reading repeated to fill one window, exactly as `Streamer`
/// does on a live drive, so every network learns from the starting conditions it will meet.
struct SeqData {
    /// Moments corrected in each stretch of `T + marks - 1` readings.
    static let marks = 8
    /// Earlier readings a recurrent network runs through before each stretch, without being corrected.
    /// On a drive its state builds up over hundreds of readings, so it has to practise with one that has.
    static let runUp = 128
    let F: Int, O: Int, T: Int
    var x: [Float] = [], y: [Float] = [], starts: [Int] = []
    /// Row where the segment holding each start begins.
    var opens: [Int: Int] = [:]
    init(F: Int, O: Int, T: Int) { self.F = F; self.O = O; self.T = T }
    var rows: Int { x.count / F }
    var stretch: Int { T + SeqData.marks - 1 }

    mutating func append(x sx: [Float], y sy: [Float]) {
        guard !sx.isEmpty else { return }
        let base = rows
        for _ in 1..<T { x += sx[0..<F]; y += sy[0..<O] }
        x += sx; y += sy
        let n = rows - base
        if n >= stretch { for i in 0...(n - stretch) { starts.append(base + i); opens[base + i] = base } }
    }
}

public typealias StepReport = (_ step: Int, _ total: Int, _ loss: Float) -> Void

public enum Trainer {
    /// Stretches per step. Each is corrected at `SeqData.marks` moments.
    static let batch = 32
    /// Rates every family was tried at. See `Lab.tune`.
    public static let rates: [Float] = [0.0005, 0.001, 0.002, 0.004, 0.008, 0.016, 0.032]
    /// Best of `rates` for each family and task, chosen by the same search for all of them:
    /// highest practice score averaged over several device sizes and three random starts.
    /// For the driving tasks, ordinary driving counts equally with practice hazards (and, for Driving, practice trips). A tie goes to the lower rate.
    static func rate(_ f: Family, _ t: TaskKind) -> Float {
        switch t { //            GRU    LSTM   CNN    Transformer
        case .drive: return    [0.008, 0.008, 0.004, 0.004][f.index]
        case .route: return    [0.032, 0.032, 0.016, 0.008][f.index]
        case .road: return     [0.004, 0.016, 0.004, 0.004][f.index]
        case .language: return [0.002, 0.004, 0.004, 0.004][f.index]
        }
    }

    /// Warm-up followed by cosine decay to 5%.
    static func schedule(_ s: Int, _ total: Int) -> Float {
        if s < 40 { return Float(s + 1) / 40 }
        return 0.05 + 0.95 * 0.5 * (1 + cos(.pi * Float(s) / Float(total)))
    }

    /// Regression training steps `from..<to` of a schedule `total` steps long.
    static func fit(_ m: SeqModel, _ opt: Adam, _ data: SeqData, from: Int, to: Int, total: Int, batch: Int, lr: Float,
                    rng: inout RNG, cancel: () -> Bool, report: StepReport) {
        let T = data.T, F = data.F, O = data.O
        for s in from..<to {
            if cancel() { return }
            let at = (0..<batch).map { _ in rng.pick(data.starts) }
            // Every family is corrected on the same moments, each with at least T readings of history.
            func target(_ mark: Int) -> [Float] {
                var y = [Float](); y.reserveCapacity(batch * O)
                for a in at { let r = a + T - 1 + mark; y += data.y[r * O ..< (r + 1) * O] }
                return y
            }
            func gather(_ from: [Int], _ length: Int) -> Mat {
                let x = Mat(from.count * length, F)
                data.x.withUnsafeBufferPointer { p in
                    for (i, a) in from.enumerated() { (x.d + i * length * F).update(from: p.baseAddress! + a * F, count: length * F) }
                }
                return x
            }
            opt.zero()
            let tape = Tape(recording: true)
            var loss: Float = 0
            if let net = m as? Recurrent {
                // Reads each stretch once and is corrected on its last `marks` readings.
                var state = net.start(batch)
                for i in 0..<SeqData.runUp {
                    // Before a drive began, its first reading stands in, as it does in `Streamer`.
                    state = net.step(gather(at.map { max(data.opens[$0]!, $0 - SeqData.runUp + i) }, 1), state).state
                }
                let outs = net.forwardSteps(gather(at, data.stretch), T: data.stretch, from: T - 1, state: state.map { Mat($0.r, $0.c, $0.array) }, tape)
                for (i, o) in outs.enumerated() { loss += tape.seedMSE(o, target(i)) }
                let k = 1 / Float(outs.count)
                loss *= k
                for o in outs { for i in 0..<o.n { o.g[i] *= k } }
            } else {
                // Sees one full window ending at each of the same readings.
                let ends = (0..<SeqData.marks).flatMap { k in at.map { $0 + k } }
                let x = SeqBatch(B: ends.count, dense: gather(ends, T))
                loss = tape.seedMSE(m.forward(x, tape), (0..<SeqData.marks).flatMap(target))
            }
            tape.backward()
            opt.step(lr: lr * schedule(s, total))
            report(s + 1, total, loss)
        }
    }
}

/// Runs a trained network on a live stream the way a small device would:
/// a GRU or LSTM keeps only its state, the others keep a sliding window.
public final class Streamer {
    public let model: SeqModel
    private var state: [Mat]
    private var window: [Float] = [], fresh = true
    private let F: Int
    public init(_ m: SeqModel) {
        model = m; state = (m as? Recurrent)?.start() ?? []
        if case .dense(let f) = m.shape.input { F = f } else { F = 1 }
    }
    public func reset() { state = (model as? Recurrent)?.start() ?? []; window = []; fresh = true }

    public func push(_ x: [Float]) -> [Float] {
        let T = model.shape.T
        if let net = model as? Recurrent {
            // A new drive starts as if the first reading had lasted a whole window, for every family.
            if fresh { for _ in 1..<T { state = net.step(Mat(1, F, x), state).state }; fresh = false }
            let r = net.step(Mat(1, F, x), state)
            state = r.state
            return r.out.array
        }
        if window.isEmpty { for _ in 0..<T { window += x } }
        else { window.removeFirst(F); window += x }
        return model.forward(SeqBatch(B: 1, dense: Mat(T, F, window)), Tape(recording: false)).array
    }
}
