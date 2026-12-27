import Accelerate

/// A row-major Float matrix with an optional gradient buffer.
/// Sequence batches are stored as (B*T) rows, batch-major.
public final class Mat {
    public let r: Int, c: Int
    public let d: UnsafeMutablePointer<Float>
    public let needs: Bool
    private var grad: UnsafeMutablePointer<Float>?
    public var n: Int { r * c }

    public init(_ r: Int, _ c: Int, needs: Bool = false) {
        self.r = r; self.c = c; self.needs = needs
        d = .allocate(capacity: max(1, r * c))
        d.initialize(repeating: 0, count: max(1, r * c))
    }
    public convenience init(_ r: Int, _ c: Int, _ v: [Float]) {
        self.init(r, c)
        precondition(v.count == r * c)
        for i in 0..<v.count { d[i] = v[i] }
    }
    deinit { d.deallocate(); grad?.deallocate() }

    /// Gradient storage, allocated on first use.
    var g: UnsafeMutablePointer<Float> {
        if let grad { return grad }
        let p = UnsafeMutablePointer<Float>.allocate(capacity: max(1, n))
        p.initialize(repeating: 0, count: max(1, n))
        grad = p
        return p
    }
    func zeroGrad() { if let grad { vDSP_vclr(grad, 1, vDSP_Length(n)) } }
    public var array: [Float] { Array(UnsafeBufferPointer(start: d, count: n)) }
}

/// Reverse-mode automatic differentiation: every operation appends its own
/// backward step, and `backward` replays them last to first.
/// A GRU unrolled on this tape is trained by backpropagation through time.
public final class Tape {
    public let recording: Bool
    private var steps: [() -> Void] = []
    public init(recording: Bool) { self.recording = recording }

    func out(_ r: Int, _ c: Int) -> Mat { Mat(r, c, needs: recording) }
    @inline(__always) func rec(_ f: @escaping () -> Void) { if recording { steps.append(f) } }

    /// The caller seeds the gradient of the loss output first.
    func backward() {
        for s in steps.reversed() { s() }
        steps.removeAll(keepingCapacity: true)
    }

    // MARK: Linear algebra

    func matmul(_ a: Mat, _ b: Mat) -> Mat {
        precondition(a.c == b.r)
        let o = out(a.r, b.c)
        gemm(false, false, a.r, b.c, a.c, a.d, a.c, b.d, b.c, 0, o.d, o.c)
        rec {
            if a.needs { gemm(false, true, a.r, a.c, b.c, o.g, o.c, b.d, b.c, 1, a.g, a.c) }
            if b.needs { gemm(true, false, b.r, b.c, a.r, a.d, a.c, o.g, o.c, 1, b.g, b.c) }
        }
        return o
    }

    /// Adds a 1×c row to every row.
    func addRow(_ a: Mat, _ b: Mat) -> Mat {
        let o = out(a.r, a.c), c = a.c
        for i in 0..<a.r { for j in 0..<c { o.d[i*c+j] = a.d[i*c+j] + b.d[j] } }
        rec {
            if a.needs { for i in 0..<a.n { a.g[i] += o.g[i] } }
            if b.needs { for i in 0..<a.r { for j in 0..<c { b.g[j] += o.g[i*c+j] } } }
        }
        return o
    }

    func add(_ a: Mat, _ b: Mat) -> Mat {
        let o = out(a.r, a.c)
        for i in 0..<a.n { o.d[i] = a.d[i] + b.d[i] }
        rec {
            if a.needs { for i in 0..<a.n { a.g[i] += o.g[i] } }
            if b.needs { for i in 0..<a.n { b.g[i] += o.g[i] } }
        }
        return o
    }

    func mul(_ a: Mat, _ b: Mat) -> Mat {
        let o = out(a.r, a.c)
        for i in 0..<a.n { o.d[i] = a.d[i] * b.d[i] }
        rec {
            if a.needs { for i in 0..<a.n { a.g[i] += o.g[i] * b.d[i] } }
            if b.needs { for i in 0..<a.n { b.g[i] += o.g[i] * a.d[i] } }
        }
        return o
    }

    /// (1 - z) * h + z * c : the GRU state update.
    func blend(_ h: Mat, _ c: Mat, _ z: Mat) -> Mat {
        let o = out(h.r, h.c)
        for i in 0..<h.n { o.d[i] = h.d[i] + z.d[i] * (c.d[i] - h.d[i]) }
        rec {
            for i in 0..<h.n {
                let g = o.g[i]
                if h.needs { h.g[i] += g * (1 - z.d[i]) }
                c.g[i] += g * z.d[i]
                z.g[i] += g * (c.d[i] - h.d[i])
            }
        }
        return o
    }

    // MARK: Nonlinearities

    func tanh(_ a: Mat) -> Mat {
        let o = out(a.r, a.c)
        var n = Int32(a.n)
        vvtanhf(o.d, a.d, &n)
        rec { for i in 0..<a.n { a.g[i] += o.g[i] * (1 - o.d[i] * o.d[i]) } }
        return o
    }
    func sigmoid(_ a: Mat) -> Mat {
        let o = out(a.r, a.c)
        var n = Int32(a.n)
        for i in 0..<a.n { o.d[i] = a.d[i] * 0.5 }
        vvtanhf(o.d, o.d, &n)
        for i in 0..<a.n { o.d[i] = 0.5 + 0.5 * o.d[i] }
        rec { for i in 0..<a.n { a.g[i] += o.g[i] * o.d[i] * (1 - o.d[i]) } }
        return o
    }
    func relu(_ a: Mat) -> Mat {
        let o = out(a.r, a.c)
        for i in 0..<a.n { o.d[i] = max(0, a.d[i]) }
        rec { for i in 0..<a.n where a.d[i] > 0 { a.g[i] += o.g[i] } }
        return o
    }

    func layerNorm(_ a: Mat, gain: Mat, bias: Mat) -> Mat {
        let o = out(a.r, a.c), c = a.c
        let norm = Mat(a.r, c), inv = Mat(a.r, 1)
        for i in 0..<a.r {
            let x = a.d + i*c, y = norm.d + i*c
            var m: Float = 0, v: Float = 0
            for j in 0..<c { m += x[j] }
            m /= Float(c)
            for j in 0..<c { let t = x[j] - m; v += t*t }
            let s = 1 / (v / Float(c) + 1e-5).squareRoot()
            inv.d[i] = s
            for j in 0..<c { y[j] = (x[j] - m) * s; o.d[i*c+j] = y[j] * gain.d[j] + bias.d[j] }
        }
        rec {
            for i in 0..<a.r {
                let y = norm.d + i*c, go = o.g + i*c, ga = a.g + i*c
                var sum: Float = 0, dot: Float = 0
                for j in 0..<c {
                    gain.g[j] += go[j] * y[j]; bias.g[j] += go[j]
                    let t = go[j] * gain.d[j]
                    sum += t; dot += t * y[j]
                }
                sum /= Float(c); dot /= Float(c)
                for j in 0..<c { ga[j] += (go[j] * gain.d[j] - sum - y[j] * dot) * inv.d[i] }
            }
        }
        return o
    }

    // MARK: Shape operations

    func cols(_ a: Mat, _ from: Int, _ count: Int) -> Mat {
        let o = out(a.r, count)
        for i in 0..<a.r { for j in 0..<count { o.d[i*count+j] = a.d[i*a.c+from+j] } }
        rec { for i in 0..<a.r { for j in 0..<count { a.g[i*a.c+from+j] += o.g[i*count+j] } } }
        return o
    }

    /// Row t of every sequence: (B*T)×c → B×c.
    func atTime(_ a: Mat, T: Int, t: Int) -> Mat {
        let B = a.r / T, c = a.c, o = out(B, c)
        for b in 0..<B { for j in 0..<c { o.d[b*c+j] = a.d[(b*T+t)*c+j] } }
        rec { if a.needs { for b in 0..<B { for j in 0..<c { a.g[(b*T+t)*c+j] += o.g[b*c+j] } } } }
        return o
    }

    /// Same data, new shape.
    func reshape(_ a: Mat, _ r: Int, _ c: Int) -> Mat {
        precondition(a.n == r * c)
        let o = out(r, c)
        o.d.update(from: a.d, count: a.n)
        rec { if a.needs { for i in 0..<a.n { a.g[i] += o.g[i] } } }
        return o
    }

    /// Gathers causal sliding windows so that a 1-D convolution becomes a
    /// matrix product: (B*T)×c → (B*T')×(k*c), with T' = ceil(T/stride).
    /// The newest sample is always covered by the last window.
    func unfold(_ a: Mat, T: Int, k: Int, stride: Int) -> Mat {
        let B = a.r / T, c = a.c, T2 = (T + stride - 1) / stride
        let o = out(B * T2, k * c)
        func each(_ f: (Int, Int) -> Void) {
            for b in 0..<B { for t in 0..<T2 {
                let end = T - 1 - (T2 - 1 - t) * stride
                for q in 0..<k {
                    let src = end - (k - 1 - q)
                    if src >= 0 { f((b*T + src) * c, (b*T2 + t) * k * c + q * c) }
                }
            } }
        }
        each { s, e in for j in 0..<c { o.d[e+j] = a.d[s+j] } }
        rec { if a.needs { each { s, e in for j in 0..<c { a.g[s+j] += o.g[e+j] } } } }
        return o
    }

    func maxOverTime(_ a: Mat, T: Int) -> Mat {
        let B = a.r / T, c = a.c, o = out(B, c)
        var arg = [Int](repeating: 0, count: B * c)
        for b in 0..<B { for j in 0..<c {
            var best = b*T*c + j
            for t in 1..<T where a.d[(b*T+t)*c+j] > a.d[best] { best = (b*T+t)*c + j }
            arg[b*c+j] = best; o.d[b*c+j] = a.d[best]
        } }
        rec { for i in 0..<arg.count { a.g[arg[i]] += o.g[i] } }
        return o
    }

    func embed(_ table: Mat, _ ids: [Int32]) -> Mat {
        let c = table.c, o = out(ids.count, c)
        for i in 0..<ids.count { for j in 0..<c { o.d[i*c+j] = table.d[Int(ids[i])*c+j] } }
        rec { for i in 0..<ids.count { for j in 0..<c { table.g[Int(ids[i])*c+j] += o.g[i*c+j] } } }
        return o
    }

    // MARK: Attention

    /// Multi-head scaled dot-product attention over B sequences of T rows. `q` may ask
    /// for fewer rows than T, which saves work when only some answers are needed.
    func attention(_ q: Mat, _ k: Mat, _ v: Mat, T: Int, heads H: Int) -> Mat {
        let B = k.r / T, N = q.r / B, c = q.c, hd = c / H, o = out(q.r, c)
        let scale = 1 / Float(hd).squareRoot()
        let A = Mat(B * H * N, T)
        for b in 0..<B { for h in 0..<H {
            let off = b*T*c + h*hd, at = b*N*c + h*hd, w = A.d + (b*H + h)*N*T
            gemm(false, true, N, T, hd, q.d + at, c, k.d + off, c, 0, w, T, alpha: scale)
            for i in 0..<N { softmaxRow(w + i*T, T) }
            gemm(false, false, N, hd, T, w, T, v.d + off, c, 0, o.d + at, c)
        } }
        rec {
            let dS = Mat(N, T)
            for b in 0..<B { for h in 0..<H {
                let off = b*T*c + h*hd, at = b*N*c + h*hd, w = A.d + (b*H + h)*N*T
                gemm(true, false, T, hd, N, w, T, o.g + at, c, 1, v.g + off, c)
                gemm(false, true, N, T, hd, o.g + at, c, v.d + off, c, 0, dS.d, T)
                for i in 0..<N {
                    var dot: Float = 0
                    for j in 0..<T { dot += dS.d[i*T+j] * w[i*T+j] }
                    for j in 0..<T { dS.d[i*T+j] = w[i*T+j] * (dS.d[i*T+j] - dot) }
                }
                gemm(false, false, N, hd, T, dS.d, T, k.d + off, c, 1, q.g + at, c, alpha: scale)
                gemm(true, false, T, hd, N, dS.d, T, q.d + at, c, 1, k.g + off, c, alpha: scale)
            } }
        }
        return o
    }

    // MARK: Losses (seed the output gradient and return the mean loss)

    func seedMSE(_ p: Mat, _ y: [Float]) -> Float {
        var loss: Float = 0
        let k = 1 / Float(p.n)
        for i in 0..<p.n { let e = p.d[i] - y[i]; loss += e*e; if recording { p.g[i] += 2 * e * k } }
        return loss * k
    }
    func seedCrossEntropy(_ p: Mat, _ y: [Int32]) -> Float {
        var loss: Float = 0
        let row = Mat(1, p.c), k = 1 / Float(p.r)
        for i in 0..<p.r {
            for j in 0..<p.c { row.d[j] = p.d[i*p.c+j] }
            softmaxRow(row.d, p.c)
            loss -= log(max(row.d[Int(y[i])], 1e-9))
            if recording { for j in 0..<p.c { p.g[i*p.c+j] += (row.d[j] - (Int(y[i]) == j ? 1 : 0)) * k } }
        }
        return loss * k
    }
}

@inline(__always)
func softmaxRow(_ w: UnsafeMutablePointer<Float>, _ n: Int) {
    var m = w[0]
    for j in 1..<max(1, n) where w[j] > m { m = w[j] }
    var s: Float = 0
    for j in 0..<n { w[j] = expf(w[j] - m); s += w[j] }
    for j in 0..<n { w[j] /= s }
}

/// o = alpha * op(a) * op(b) + beta * o, where op(a) is m×k and op(b) is k×n.
@inline(__always)
func gemm(_ ta: Bool, _ tb: Bool, _ m: Int, _ n: Int, _ k: Int,
          _ a: UnsafePointer<Float>, _ lda: Int, _ b: UnsafePointer<Float>, _ ldb: Int,
          _ beta: Float, _ o: UnsafeMutablePointer<Float>, _ ldo: Int, alpha: Float = 1) {
    cblas_sgemm(CblasRowMajor, ta ? CblasTrans : CblasNoTrans, tb ? CblasTrans : CblasNoTrans,
                __LAPACK_int(m), __LAPACK_int(n), __LAPACK_int(k), alpha,
                a, __LAPACK_int(lda), b, __LAPACK_int(ldb), beta, o, __LAPACK_int(ldo))
}
