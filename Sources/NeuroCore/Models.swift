import Foundation

public enum Family: String, CaseIterable, Codable, Identifiable, Sendable {
    case gru, lstm, cnn, transformer
    public var id: String { rawValue }
    public var title: String { ["GRU", "LSTM", "CNN", "Transformer"][index] }
    public var index: Int { Family.allCases.firstIndex(of: self)! }
}

public enum Precision: String, CaseIterable, Codable, Identifiable, Sendable {
    case float32, int8, int4
    public var id: String { rawValue }
    public var title: String { ["32-bit", "8-bit", "4-bit"][Precision.allCases.firstIndex(of: self)!] }
    public var bits: Int { self == .float32 ? 32 : self == .int8 ? 8 : 4 }
}

/// What a task feeds in and expects out.
public struct TaskShape: Sendable {
    public enum Input: Sendable { case dense(features: Int), tokens(vocab: Int) }
    public enum Readout: Sendable { case regression, classification }
    public var input: Input
    public var T: Int
    public var outputs: Int
    public var readout: Readout
}

public struct SeqBatch {
    public var B: Int
    public var dense: Mat?
    public var tokens: [Int32]?
    public init(B: Int, dense: Mat? = nil, tokens: [Int32]? = nil) { self.B = B; self.dense = dense; self.tokens = tokens }
}

/// Memory an on-device deployment would need.
public struct Footprint: Codable, Sendable {
    public var weightBytes = 0
    /// Peak buffers during one prediction, held as 32-bit floats. Every family is counted by the
    /// same rule: the least memory that still gives exactly its answer. `lean` proves each figure.
    public var workingBytes = 0
    public var total: Int { weightBytes + workingBytes }
}

/// The two separate limits of a small device: flash for weights, RAM for buffers.
public struct Budget: Codable, Hashable, Sendable {
    public var storage: Int, ram: Int, precision: Precision
    public init(storage: Int, ram: Int, precision: Precision = .int8) { self.storage = storage; self.ram = ram; self.precision = precision }
    public func fits(_ f: Footprint) -> Bool { f.weightBytes <= storage && f.workingBytes <= ram }
}

/// A fixed block of memory. Asking for more than it holds stops the program.
final class Arena {
    private let base: UnsafeMutablePointer<Float>, size: Int
    private(set) var used = 0
    init(_ n: Int) { size = n; base = .allocate(capacity: max(1, n)); base.initialize(repeating: 0, count: max(1, n)) }
    deinit { base.deallocate() }
    func take(_ n: Int) -> UnsafeMutablePointer<Float> {
        precondition(used + n <= size, "out of working memory")
        defer { used += n }
        return base + used
    }
}
struct LeanInput {
    var dense: [Float]?, tokens: [Int32]?
    /// Copies the window into the arena. Word numbers take one byte each, four to a float.
    func store(_ a: Arena, T: Int) -> (dense: UnsafeMutablePointer<Float>?, words: UnsafeMutablePointer<UInt8>?) {
        if let d = dense { let p = a.take(d.count); p.update(from: d, count: d.count); return (p, nil) }
        let p = UnsafeMutableRawPointer(a.take((T + 3) / 4)).assumingMemoryBound(to: UInt8.self)
        for (i, w) in tokens!.enumerated() { p[i] = UInt8(w) }
        return (nil, p)
    }
}
/// Dot product of a row vector with column j of m.
@inline(__always) private func dot(_ x: UnsafePointer<Float>, _ m: Mat, _ j: Int, row: Int = 0, n: Int? = nil) -> Float {
    var s: Float = 0
    for i in 0..<(n ?? m.r) { s += x[i] * m.d[(row + i) * m.c + j] }
    return s
}
@inline(__always) private func sigmoid(_ x: Float) -> Float { 0.5 + 0.5 * Foundation.tanh(x * 0.5) }

public class SeqModel {
    public let shape: TaskShape
    public let width: Int
    public fileprivate(set) var params: [Mat] = []
    fileprivate var isMatrix: [Bool] = []
    fileprivate var rng: RNG

    fileprivate init(_ shape: TaskShape, width: Int, seed: Int) {
        self.shape = shape; self.width = width; rng = RNG(seed)
    }

    /// Xavier-initialised weight matrix.
    fileprivate func weight(_ r: Int, _ c: Int, gain: Float = 1) -> Mat {
        let m = Mat(r, c, needs: true)
        let s = gain * (2 / Float(r + c)).squareRoot()
        for i in 0..<m.n { m.d[i] = rng.normal() * s }
        params.append(m); isMatrix.append(true)
        return m
    }
    fileprivate func vector(_ c: Int, _ v: Float = 0) -> Mat {
        let m = Mat(1, c, needs: true)
        for i in 0..<c { m.d[i] = v }
        params.append(m); isMatrix.append(false)
        return m
    }
    fileprivate func inputLayer() -> Mat {
        switch shape.input {
        case .dense(let f): return weight(f, width)
        case .tokens(let v):
            let m = weight(v, width)
            for i in 0..<m.n { m.d[i] = rng.normal() * 0.3 }
            return m
        }
    }

    public func forward(_ x: SeqBatch, _ tape: Tape) -> Mat { fatalError("abstract") }
    /// Floats of peak working memory for a single prediction made by `lean`.
    var workingFloats: Int { fatalError("abstract") }
    /// One prediction from a full window, using no buffers beyond those taken from the arena.
    func lean(_ x: LeanInput, _ a: Arena) -> [Float] { fatalError("abstract") }
    /// Runs `lean` in an arena of exactly the memory this network claims to need.
    func leanPrediction(dense: [Float]? = nil, tokens: [Int32]? = nil) -> [Float] {
        let a = Arena(workingFloats), out = lean(LeanInput(dense: dense, tokens: tokens), a)
        precondition(a.used == workingFloats, "\(type(of: self)) claims \(workingFloats) floats but used \(a.used)")
        return out
    }
    /// Multiply-accumulates to update the prediction when one new sample arrives.
    public var macs: Int { fatalError("abstract") }
    public var layout: String { fatalError("abstract") }

    public var paramCount: Int { params.reduce(0) { $0 + $1.n } }

    public func footprint(_ p: Precision) -> Footprint {
        var bits = 0
        for (m, isMat) in zip(params, isMatrix) {
            // Quantised matrices also store one 32-bit scale per output column.
            bits += isMat && p != .float32 ? m.n * p.bits + m.c * 32 : m.n * 32
        }
        return Footprint(weightBytes: (bits + 7) / 8, workingBytes: workingFloats * 4)
    }

    /// Rounds every weight matrix to the grid a packed `p`-bit model would hold.
    /// Arithmetic still runs in Float32, so accuracy loss is real but speed is not affected.
    public func quantize(_ p: Precision) {
        guard p != .float32 else { return }
        let top = Float((1 << (p.bits - 1)) - 1)
        for (m, isMat) in zip(params, isMatrix) where isMat {
            for j in 0..<m.c {
                var peak: Float = 0
                for i in 0..<m.r { peak = max(peak, abs(m.d[i*m.c+j])) }
                guard peak > 0 else { continue }
                let s = peak / top
                for i in 0..<m.r { m.d[i*m.c+j] = (m.d[i*m.c+j] / s).rounded() * s }
            }
        }
    }

    public static func make(_ f: Family, _ s: TaskShape, width: Int, layers: Int = 1, seed: Int) -> SeqModel {
        switch f {
        case .gru: return GRU(s, width: width, seed: seed)
        case .lstm: return LSTM(s, width: width, seed: seed)
        case .cnn: return ConvNet(s, width: width, seed: seed)
        case .transformer: return Transformer(s, width: width, layers: layers, seed: seed)
        }
    }

    /// The largest member of a family whose weights fit in storage and buffers fit in RAM.
    /// Returns nil when even the smallest one does not fit.
    public static func largest(_ f: Family, _ s: TaskShape, budget: Budget, seed: Int) -> SeqModel? {
        func best(_ widths: [Int], _ layers: Int) -> SeqModel? {
            for w in widths.reversed() {
                let m = make(f, s, width: w, layers: layers, seed: seed)
                if budget.fits(m.footprint(budget.precision)) { return m }
            }
            return nil
        }
        switch f {
        case .gru, .lstm: return best(Array(stride(from: 4, through: 64, by: 2)), 1)
        case .cnn: return best(Array(stride(from: 4, through: 64, by: 2)), 1)
        case .transformer:
            // Depth is only worth paying for once each layer is reasonably wide.
            if let deep = best(Array(stride(from: 16, through: 48, by: 4)), 2) { return deep }
            return best(Array(stride(from: 4, through: 48, by: 4)), 1)
        }
    }
}

// MARK: - Recurrent networks

/// Shared by the GRU and LSTM: unrolling through time, output layer and streaming.
/// Only the state is kept between samples, so the input window is never stored.
public class Recurrent: SeqModel {
    fileprivate var emb: Mat?
    fileprivate var inDim = 0
    fileprivate var Wo, bo: Mat!

    fileprivate override init(_ s: TaskShape, width d: Int, seed: Int) {
        super.init(s, width: d, seed: seed)
        switch s.input {
        case .dense(let f): inDim = f
        case .tokens: emb = inputLayer(); inDim = d
        }
        build(d)
        Wo = weight(d, s.outputs); bo = vector(s.outputs)
    }
    fileprivate func build(_ d: Int) { fatalError("abstract") }
    /// Advances the state by one sample. The first entry is always the visible hidden state.
    fileprivate func cell(_ x: Mat, _ state: [Mat], _ t: Tape) -> [Mat] { fatalError("abstract") }
    fileprivate var stateCount: Int { 1 }

    public func start(_ B: Int = 1) -> [Mat] { (0..<stateCount).map { _ in Mat(B, width) } }
    private func readout(_ h: Mat, _ t: Tape) -> Mat { t.addRow(t.matmul(h, Wo), bo) }

    public override func forward(_ x: SeqBatch, _ tape: Tape) -> Mat {
        let seq = emb.map { tape.embed($0, x.tokens!) } ?? x.dense!
        var s = start(x.B)
        for t in 0..<shape.T { s = cell(tape.atTime(seq, T: shape.T, t: t), s, tape) }
        return readout(s[0], tape)
    }

    /// Predictions after every step from `from` on, concatenated in time order.
    func forwardSteps(_ x: Mat, T: Int, from: Int, state: [Mat], _ tape: Tape) -> [Mat] {
        var s = state, outs: [Mat] = []
        for t in 0..<T {
            s = cell(tape.atTime(x, T: T, t: t), s, tape)
            if t >= from { outs.append(readout(s[0], tape)) }
        }
        return outs
    }

    /// Advances the state in place. `new` and `spare` are scratch vectors.
    fileprivate func leanCell(_ x: UnsafePointer<Float>, _ s: [UnsafeMutablePointer<Float>], _ scratch: [UnsafeMutablePointer<Float>]) { fatalError("abstract") }
    /// A stream needs only the newest reading, the state and scratch: three vectors for either network.
    override var workingFloats: Int { (emb == nil ? inDim : 1) + 3 * width + shape.outputs }
    override func lean(_ x: LeanInput, _ a: Arena) -> [Float] {
        let now = a.take(emb == nil ? inDim : 1)
        let state = (0..<stateCount).map { _ in a.take(width) }, scratch = (stateCount..<3).map { _ in a.take(width) }
        for t in 0..<shape.T {
            // A word's vector is read straight from the weights in storage.
            if let emb { leanCell(emb.d + Int(x.tokens![t]) * width, state, scratch) }
            else { for j in 0..<inDim { now[j] = x.dense![t*inDim+j] }; leanCell(now, state, scratch) }
        }
        let out = a.take(shape.outputs)
        for j in 0..<shape.outputs { out[j] = dot(state[0], Wo, j) + bo.d[j] }
        return (0..<shape.outputs).map { out[$0] }
    }

    /// One streaming update from the previous state.
    public func step(_ x: Mat, _ state: [Mat]) -> (out: Mat, state: [Mat]) {
        let t = Tape(recording: false), s = cell(x, state, t)
        return (readout(s[0], t), s)
    }
}

/// Gated recurrent unit: two gates and one state vector.
public final class GRU: Recurrent {
    private var Wx, Uzr, Uh, b: Mat!

    fileprivate override func build(_ d: Int) {
        Wx = weight(inDim, 3*d); Uzr = weight(d, 2*d); Uh = weight(d, d); b = vector(3*d)
        for i in 0..<d { b.d[i] = -1 } // start by remembering
    }
    fileprivate override func cell(_ x: Mat, _ state: [Mat], _ t: Tape) -> [Mat] {
        let d = width, h = state[0]
        let a = t.addRow(t.matmul(x, Wx), b)
        let hz = t.matmul(h, Uzr)
        let z = t.sigmoid(t.add(t.cols(a, 0, d), t.cols(hz, 0, d)))
        let r = t.sigmoid(t.add(t.cols(a, d, d), t.cols(hz, d, d)))
        let c = t.tanh(t.add(t.cols(a, 2*d, d), t.matmul(t.mul(r, h), Uh)))
        return [t.blend(h, c, z)]
    }
    // State, reset state and new state. Gates are used one unit at a time.
    fileprivate override func leanCell(_ x: UnsafePointer<Float>, _ s: [UnsafeMutablePointer<Float>], _ scratch: [UnsafeMutablePointer<Float>]) {
        let d = width, h = s[0], kept = scratch[0], new = scratch[1]
        for j in 0..<d { kept[j] = sigmoid(dot(x, Wx, d+j) + b.d[d+j] + dot(h, Uzr, d+j)) * h[j] }
        for j in 0..<d {
            let z = sigmoid(dot(x, Wx, j) + b.d[j] + dot(h, Uzr, j))
            let c = Foundation.tanh(dot(x, Wx, 2*d+j) + b.d[2*d+j] + dot(kept, Uh, j))
            new[j] = h[j] + z * (c - h[j])
        }
        h.update(from: new, count: d)
    }
    public override var macs: Int { Wx.n + Uzr.n + Uh.n + Wo.n }
    public override var layout: String { "\(width) hidden units" }
}

/// Long short-term memory: three gates, a hidden state and a separate memory cell.
public final class LSTM: Recurrent {
    private var Wx, Uh, b: Mat!

    fileprivate override func build(_ d: Int) {
        Wx = weight(inDim, 4*d); Uh = weight(d, 4*d); b = vector(4*d)
        for i in d..<2*d { b.d[i] = 1 } // forget gate starts open, so memory is kept
    }
    fileprivate override var stateCount: Int { 2 }
    fileprivate override func cell(_ x: Mat, _ state: [Mat], _ t: Tape) -> [Mat] {
        let d = width
        let a = t.add(t.addRow(t.matmul(x, Wx), b), t.matmul(state[0], Uh))
        let input = t.sigmoid(t.cols(a, 0, d)), forget = t.sigmoid(t.cols(a, d, d)), output = t.sigmoid(t.cols(a, 2*d, d))
        let candidate = t.tanh(t.cols(a, 3*d, d))
        let memory = t.add(t.mul(forget, state[1]), t.mul(input, candidate))
        return [t.mul(output, t.tanh(memory)), memory]
    }
    // Hidden state, memory cell and new hidden state. Gates are used one unit at a time.
    fileprivate override func leanCell(_ x: UnsafePointer<Float>, _ s: [UnsafeMutablePointer<Float>], _ scratch: [UnsafeMutablePointer<Float>]) {
        let d = width, h = s[0], memory = s[1], new = scratch[0]
        for j in 0..<d {
            func a(_ k: Int) -> Float { dot(x, Wx, k*d+j) + b.d[k*d+j] + dot(h, Uh, k*d+j) }
            memory[j] = sigmoid(a(1)) * memory[j] + sigmoid(a(0)) * Foundation.tanh(a(3))
            new[j] = sigmoid(a(2)) * Foundation.tanh(memory[j])
        }
        h.update(from: new, count: d)
    }
    public override var macs: Int { Wx.n + Uh.n + Wo.n }
    public override var layout: String { "\(width) hidden units" }
}

// MARK: - Convolutional network

/// Causal 1-D convolutions over time with stride 2.
public final class ConvNet: SeqModel {
    private var emb: Mat?
    private var W: [Mat] = [], b: [Mat] = []
    private var Wo, bo: Mat!
    private var inDim = 0
    private let kernels: [Int], strides: [Int]
    private var lengths: [Int] = []

    fileprivate override init(_ s: TaskShape, width c: Int, seed: Int) {
        let text = s.readout == .classification
        kernels = [3, 3]
        strides = text ? [1, 1] : kernels.map { _ in 2 }
        super.init(s, width: c, seed: seed)
        switch s.input {
        case .dense(let f): inDim = f
        case .tokens: emb = inputLayer(); inDim = c
        }
        var ch = inDim, T = s.T
        for (k, st) in zip(kernels, strides) {
            W.append(weight(k * ch, c, gain: 1.4)); b.append(vector(c))
            ch = c; T = (T + st - 1) / st; lengths.append(T)
        }
        Wo = weight(text ? c : T * c, s.outputs); bo = vector(s.outputs)
    }

    public override func forward(_ x: SeqBatch, _ t: Tape) -> Mat {
        var h = emb.map { t.embed($0, x.tokens!) } ?? x.dense!
        var T = shape.T
        for i in W.indices {
            h = t.relu(t.addRow(t.matmul(t.unfold(h, T: T, k: kernels[i], stride: strides[i]), W[i]), b[i]))
            T = lengths[i]
        }
        h = shape.readout == .classification ? t.maxOverTime(h, T: T) : t.reshape(h, x.B, T * width)
        return t.addRow(t.matmul(h, Wo), bo)
    }

    // The window, the first layer's newest three outputs, and for text the running maximum.
    // The second layer's outputs go straight into the result, one at a time.
    override var workingFloats: Int {
        (emb == nil ? shape.T * inDim : (shape.T + 3) / 4 + width) + kernels[1] * width + shape.outputs
    }
    override func lean(_ x: LeanInput, _ a: Arena) -> [Float] {
        let T = shape.T, d = width, O = shape.outputs, k0 = kernels[0], k1 = kernels[1]
        let (window, words) = x.store(a, T: T), ring = a.take(k1 * d)
        let best = emb == nil ? nil : a.take(d), out = a.take(O)
        for j in 0..<O { out[j] = bo.d[j] }
        var made = 0
        for t in 0..<lengths[1] {
            let end = lengths[0] - 1 - (lengths[1] - 1 - t) * strides[1]
            while made <= end {
                let last = T - 1 - (lengths[0] - 1 - made) * strides[0]
                for j in 0..<d {
                    var s = b[0].d[j]
                    for q in 0..<k0 where last - (k0 - 1 - q) >= 0 {
                        let i = last - (k0 - 1 - q)
                        let row = emb.map { UnsafePointer($0.d + Int(words![i]) * d) } ?? UnsafePointer(window! + i * inDim)
                        s += dot(row, W[0], j, row: q * inDim, n: inDim)
                    }
                    ring[made % k1 * d + j] = max(0, s)
                }
                made += 1
            }
            for j in 0..<d {
                var s = b[1].d[j]
                for q in 0..<k1 where end - (k1 - 1 - q) >= 0 { s += dot(ring + (end - (k1 - 1 - q)) % k1 * d, W[1], j, row: q * d, n: d) }
                s = max(0, s)
                if let best { best[j] = t == 0 ? s : max(best[j], s) }
                else { for o in 0..<O { out[o] += s * Wo.d[(t*d + j) * O + o] } }
            }
        }
        if let best { for o in 0..<O { out[o] += dot(best, Wo, o) } }
        return (0..<O).map { out[$0] }
    }
    public override var macs: Int { zip(W, lengths).reduce(Wo.n) { $0 + $1.0.n * $1.1 } }
    public override var layout: String { "\(W.count) conv layers · \(width) channels" }
}

// MARK: - Transformer

/// Pre-norm encoder with sinusoidal positions, read out at the newest token.
public final class Transformer: SeqModel {
    private struct Block { var qkv, proj, f1, b1, f2, b2, g1, n1, g2, n2: Mat }
    private var inW: Mat!, blocks: [Block] = [], gO, nO, Wo, bo: Mat!
    private let heads: Int, tokens: Int, layers: Int
    private let pos: Mat

    fileprivate init(_ s: TaskShape, width d: Int, layers: Int, seed: Int) {
        heads = d >= 8 ? 2 : 1; tokens = s.T; self.layers = layers
        pos = Mat(tokens, d)
        for t in 0..<tokens { for j in 0..<d {
            let w = Float(tokens - 1 - t) / pow(200, Float(j / 2 * 2) / Float(d))
            pos.d[t*d+j] = 0.5 * (j % 2 == 0 ? sin(w) : cos(w))
        } }
        super.init(s, width: d, seed: seed)
        inW = inputLayer()
        for _ in 0..<layers {
            blocks.append(Block(qkv: weight(d, 3*d), proj: weight(d, d, gain: 0.5),
                                f1: weight(d, 2*d, gain: 1.4), b1: vector(2*d),
                                f2: weight(2*d, d, gain: 0.5), b2: vector(d),
                                g1: vector(d, 1), n1: vector(d), g2: vector(d, 1), n2: vector(d)))
        }
        gO = vector(d, 1); nO = vector(d); Wo = weight(d, s.outputs); bo = vector(s.outputs)
    }

    public override func forward(_ x: SeqBatch, _ t: Tape) -> Mat {
        let d = width, T = tokens
        var h: Mat
        if let ids = x.tokens { h = t.embed(inW, ids) }
        else { h = t.matmul(x.dense!, inW) }
        let P = Mat(h.r, d)
        for b in 0..<x.B { (P.d + b*T*d).update(from: pos.d, count: T*d) }
        h = t.add(h, P)
        for (i, k) in blocks.enumerated() {
            let q = t.matmul(t.layerNorm(h, gain: k.g1, bias: k.n1), k.qkv)
            var ask = t.cols(q, 0, d)
            // Only the newest position is read out, so the last layer works out only that one.
            if i == blocks.count - 1 { ask = t.atTime(ask, T: T, t: T - 1); h = t.atTime(h, T: T, t: T - 1) }
            let a = t.attention(ask, t.cols(q, d, d), t.cols(q, 2*d, d), T: T, heads: heads)
            h = t.add(h, t.matmul(a, k.proj))
            let f = t.relu(t.addRow(t.matmul(t.layerNorm(h, gain: k.g2, bias: k.n2), k.f1), k.b1))
            h = t.add(h, t.addRow(t.matmul(f, k.f2), k.b2))
        }
        let last = t.layerNorm(h, gain: gO, bias: nO)
        return t.addRow(t.matmul(last, Wo), bo)
    }

    // The window, four vectors for the row in hand, and one running maximum and total per head.
    // The last layer adds each position into its answer in turn, so it stores none of them.
    // Every earlier layer keeps keys and values for all positions, plus three more vectors.
    override var workingFloats: Int {
        var window = (tokens + 3) / 4
        if case .dense(let f) = shape.input { window = tokens * f }
        return window + (layers - 1) * (2 * tokens + 3) * width + 4 * width + 2 * heads + shape.outputs
    }
    override func lean(_ x: LeanInput, _ a: Arena) -> [Float] {
        let d = width, T = tokens, H = heads, hd = d / H, scale = 1 / Float(hd).squareRoot()
        precondition(layers <= 2)
        let (window, words) = x.store(a, T: T)
        let r = a.take(d), n = a.take(d), q = a.take(d), sum = a.take(d), top = a.take(H), total = a.take(H)
        func embed(_ t: Int, _ o: UnsafeMutablePointer<Float>) {
            for j in 0..<d { o[j] = pos.d[t*d+j] + (words.map { inW.d[Int($0[t])*d+j] } ?? dot(window! + t * inW.r, inW, j)) }
        }
        func norm(_ x: UnsafeMutablePointer<Float>, _ g: Mat, _ b: Mat) {
            var m: Float = 0, v: Float = 0
            for j in 0..<d { m += x[j] }; m /= Float(d)
            for j in 0..<d { v += (x[j] - m) * (x[j] - m) }
            let s = 1 / (v / Float(d) + 1e-5).squareRoot()
            for j in 0..<d { n[j] = (x[j] - m) * s * g.d[j] + b.d[j] }
        }
        func clear(_ sum: UnsafeMutablePointer<Float>) { for j in 0..<d { sum[j] = 0 }; for h in 0..<H { top[h] = -.infinity; total[h] = 0 } }
        /// Adds one position to a softmax average, rescaling whenever a new highest score appears.
        func absorb(_ h: Int, _ score: Float, _ sum: UnsafeMutablePointer<Float>, _ value: (Int) -> Float) {
            if score > top[h] {
                let k = expf(top[h] - score)
                total[h] *= k; for j in h*hd..<(h+1)*hd { sum[j] *= k }
                top[h] = score
            }
            let w = expf(score - top[h])
            total[h] += w; for j in h*hd..<(h+1)*hd { sum[j] += w * value(j) }
        }
        /// Finishes a layer for the row held in `r`: adds attention, then the two-step network.
        func finish(_ k: Block, _ r: UnsafeMutablePointer<Float>, _ sum: UnsafeMutablePointer<Float>) {
            for j in 0..<d { sum[j] /= total[j / hd] }
            for j in 0..<d { r[j] += dot(sum, k.proj, j) }
            norm(r, k.g2, k.n2)
            for j in 0..<d { r[j] += k.b2.d[j] }
            for i in 0..<2*d {
                let f = max(0, dot(n, k.f1, i) + k.b1.d[i])
                if f > 0 { for j in 0..<d { r[j] += f * k.f2.d[i*d+j] } }
            }
        }
        let result: UnsafeMutablePointer<Float>, last = blocks[layers - 1]
        if layers == 1 {
            embed(T - 1, r); norm(r, last.g1, last.n1)
            for j in 0..<d { q[j] = dot(n, last.qkv, j) }
            clear(sum)
            for t in 0..<T {
                embed(t, n); norm(n, last.g1, last.n1)
                for h in 0..<H {
                    var s: Float = 0
                    for j in h*hd..<(h+1)*hd { s += q[j] * dot(n, last.qkv, d+j) }
                    absorb(h, s * scale, sum) { dot(n, last.qkv, 2*d+$0) }
                }
            }
            finish(last, r, sum); result = r
        } else {
            let first = blocks[0], kv = a.take(2 * T * d), r2 = a.take(d), q2 = a.take(d), sum2 = a.take(d)
            for t in 0..<T { embed(t, r); norm(r, first.g1, first.n1); for j in 0..<2*d { kv[2*t*d+j] = dot(n, first.qkv, d+j) } }
            func row(_ t: Int) {
                embed(t, r); norm(r, first.g1, first.n1)
                for j in 0..<d { q[j] = dot(n, first.qkv, j) }
                // The running totals belong to the second layer, so this one keeps its own in loop variables.
                for h in 0..<H {
                    var peak = -Float.infinity, all: Float = 0
                    func score(_ u: Int) -> Float { var s: Float = 0; for j in h*hd..<(h+1)*hd { s += q[j] * kv[2*u*d+j] }; return s * scale }
                    for u in 0..<T { peak = max(peak, score(u)) }
                    for j in h*hd..<(h+1)*hd { sum[j] = 0 }
                    for u in 0..<T { let w = expf(score(u) - peak); all += w; for j in h*hd..<(h+1)*hd { sum[j] += w * kv[(2*u+1)*d+j] } }
                    for j in h*hd..<(h+1)*hd { sum[j] /= all }
                }
                for j in 0..<d { r[j] += dot(sum, first.proj, j) }
                norm(r, first.g2, first.n2)
                for j in 0..<d { r[j] += first.b2.d[j] }
                for i in 0..<2*d { let f = max(0, dot(n, first.f1, i) + first.b1.d[i]); if f > 0 { for j in 0..<d { r[j] += f * first.f2.d[i*d+j] } } }
            }
            row(T - 1); r2.update(from: r, count: d)
            norm(r, last.g1, last.n1)
            for j in 0..<d { q2[j] = dot(n, last.qkv, j) }
            clear(sum2)
            for t in 0..<T {
                row(t); norm(r, last.g1, last.n1)
                for h in 0..<H {
                    var s: Float = 0
                    for j in h*hd..<(h+1)*hd { s += q2[j] * dot(n, last.qkv, d+j) }
                    absorb(h, s * scale, sum2) { dot(n, last.qkv, 2*d+$0) }
                }
            }
            finish(last, r2, sum2); result = r2
        }
        norm(result, gO, nO)
        let out = a.take(shape.outputs)
        for j in 0..<shape.outputs { out[j] = dot(n, Wo, j) + bo.d[j] }
        return (0..<shape.outputs).map { out[$0] }
    }
    public override var macs: Int {
        let d = width, T = tokens
        var input = 0
        if case .dense(let f) = shape.input { input = T * f * d }
        // Earlier layers answer for every position; the last needs keys and values for all but one answer.
        return input + (layers - 1) * (T * 8 * d * d + 2 * T * T * d) + (2 * T + 6) * d * d + 2 * T * d + d * shape.outputs
    }
    public override var layout: String { "\(layers) layer\(layers == 1 ? "" : "s") · \(width) wide · \(heads) head\(heads == 1 ? "" : "s")" }
}

// MARK: - Optimiser

final class Adam {
    private let params: [Mat]
    private var m: [[Float]], v: [[Float]]
    private var t: Float = 0
    init(_ p: [Mat]) { params = p; m = p.map { .init(repeating: 0, count: $0.n) }; v = m }

    func zero() { params.forEach { $0.zeroGrad() } }

    func step(lr: Float) {
        t += 1
        var norm: Float = 0
        for p in params { let g = p.g; for i in 0..<p.n { norm += g[i] * g[i] } }
        norm = norm.squareRoot()
        guard norm.isFinite else { return }
        let clip = min(1, 1 / max(norm, 1e-6))
        let c1 = 1 - pow(0.9, t), c2 = 1 - pow(0.999, t)
        for (k, p) in params.enumerated() {
            let g = p.g, d = p.d, n = p.n
            m[k].withUnsafeMutableBufferPointer { m in v[k].withUnsafeMutableBufferPointer { v in
                for i in 0..<n {
                    let gi = g[i] * clip
                    m[i] = 0.9 * m[i] + 0.1 * gi
                    v[i] = 0.999 * v[i] + 0.001 * gi * gi
                    d[i] -= lr * (m[i] / c1) / ((v[i] / c2).squareRoot() + 1e-8)
                }
            } }
        }
    }
}
