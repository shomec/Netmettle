// Records the app's road test demo and cuts it into docs/road-tests.mp4 and docs/road-tests.gif.
// Usage, from make-demo.sh: demo <app executable> <work folder> <output folder> [--cut-only]
import AppKit
import AVFoundation
import CoreGraphics
import ScreenCaptureKit

struct Scene: Codable { var name: String, from: Double, to: Double, film: Double }
struct Take: Codable { var start: Double, scenes: [Scene], bar: Double } // bar: the share of the height that is title bar, which is cut off
func die(_ s: String) -> Never { print(s); exit(1) }

// MARK: Recording. Only the app's own window is captured, never the rest of the screen.

final class Recorder: NSObject, SCStreamOutput, @unchecked Sendable {
    let writer: AVAssetWriter, input: AVAssetWriterInput
    var stream: SCStream?, start: Double?
    init(_ url: URL, _ w: Int, _ h: Int) throws {
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 40_000_000, AVVideoMaxKeyFrameIntervalKey: 15]])
        input.expectsMediaDataInRealTime = true; writer.add(input)
    }
    func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, b.imageBuffer != nil,
              let a = CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              a.first?[.status] as? Int == SCFrameStatus.complete.rawValue else { return }
        if start == nil { writer.startWriting(); writer.startSession(atSourceTime: b.presentationTimeStamp); start = b.presentationTimeStamp.seconds }
        if input.isReadyForMoreMediaData { input.append(b) }
    }
    func begin(window id: Int, _ w: Int, _ h: Int) async throws {
        let all = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let win = all.windows.first(where: { Int($0.windowID) == id }) else { die("The app's window was not found") }
        let c = SCStreamConfiguration()
        c.width = w; c.height = h; c.showsCursor = false; c.ignoreShadowsSingleWindow = true; c.capturesAudio = false
        c.minimumFrameInterval = CMTime(value: 1, timescale: 60); c.queueDepth = 8; c.scalesToFit = true
        let s = SCStream(filter: SCContentFilter(desktopIndependentWindow: win), configuration: c, delegate: nil)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: DispatchQueue(label: "frames")); try await s.startCapture(); stream = s
    }
    func end() async throws { try await stream?.stopCapture(); input.markAsFinished(); await writer.finishWriting() }
}

// MARK: GIF. Keeps pixels that barely changed and allows small colour errors, so a minute stays small enough for a web page.

struct GIF {
    let w: Int, h: Int
    var out = Data(), shown: [SIMD3<Int32>] = [], first = true
    let still: Int32 = 150, loose: Int32 = 330 // squared colour distances
    init(_ w: Int, _ h: Int) {
        self.w = w; self.h = h
        out.append(contentsOf: Array("GIF89a".utf8) + [UInt8(w & 255), UInt8(w >> 8), UInt8(h & 255), UInt8(h >> 8), 0x70, 0, 0])
        out.append(contentsOf: [0x21, 0xFF, 11] + Array("NETSCAPE2.0".utf8) + [3, 1, 0, 0, 0]) // repeat for ever
    }
    static func far(_ a: SIMD3<Int32>, _ b: SIMD3<Int32>) -> Int32 { let d = a &- b; return d.x &* d.x &+ d.y &* d.y &* 2 &+ d.z &* d.z }
    /// Median cut over a 15-bit histogram.
    static func palette(_ px: [SIMD3<Int32>], _ n: Int) -> [SIMD3<Int32>] {
        var count = [Int](repeating: 0, count: 32768), sum = [SIMD3<Int>](repeating: .zero, count: 32768)
        for p in px { let k = Int(p.x >> 3) << 10 | Int(p.y >> 3) << 5 | Int(p.z >> 3); count[k] += 1; sum[k] &+= SIMD3(Int(p.x), Int(p.y), Int(p.z)) }
        typealias Box = (keys: [Int], n: Int, axis: Int, span: Int)
        func box(_ keys: [Int]) -> Box {
            var lo = SIMD3<Int>(repeating: 99), hi = SIMD3<Int>.zero, n = 0
            for k in keys { let c = SIMD3(k >> 10, k >> 5 & 31, k & 31); lo = pointwiseMin(lo, c); hi = pointwiseMax(hi, c); n += count[k] }
            let d = hi &- lo, a = d.y >= d.x && d.y >= d.z ? 1 : d.x >= d.z ? 0 : 2
            return (keys, n, a, d[a])
        }
        var boxes = [box((0..<32768).filter { count[$0] > 0 })]
        while boxes.count < n {
            guard let i = boxes.indices.filter({ boxes[$0].span > 0 }).max(by: { Double(boxes[$0].n).squareRoot() * Double(boxes[$0].span) < Double(boxes[$1].n).squareRoot() * Double(boxes[$1].span) }) else { break }
            let b = boxes[i], shift = [10, 5, 0][b.axis], keys = b.keys.sorted { $0 >> shift & 31 < $1 >> shift & 31 }
            var seen = 0, cut = 1
            for (j, k) in keys.enumerated() { seen += count[k]; if seen * 2 >= b.n { cut = min(max(1, j + 1), keys.count - 1); break } }
            boxes[i] = box(Array(keys[..<cut])); boxes.append(box(Array(keys[cut...])))
        }
        return boxes.map { b in let s = b.keys.reduce(SIMD3<Int>.zero) { $0 &+ sum[$1] }, m = max(1, b.n); return SIMD3(Int32(s.x / m), Int32(s.y / m), Int32(s.z / m)) }
    }
    mutating func add(_ px: [SIMD3<Int32>], hundredths: Int) {
        var keep = [Bool](repeating: false, count: px.count)
        if !first { for i in px.indices { keep[i] = Self.far(px[i], shown[i]) < still } } else { shown = px }
        let moved = px.indices.lazy.filter { !keep[$0] }.map { px[$0] }
        var pal = moved.isEmpty ? [SIMD3<Int32>(0, 0, 0)] : Self.palette(Array(moved), 127)
        while pal.count < 128 { pal.append(.zero) } // 127 means "leave as it was"
        var near = [Int16](repeating: -1, count: 32768), idx = [UInt8](repeating: 127, count: px.count)
        for i in px.indices where !keep[i] {
            let p = px[i], k = Int(p.x >> 3) << 10 | Int(p.y >> 3) << 5 | Int(p.z >> 3)
            if near[k] < 0 { var best = 0, d = Int32.max; for j in 0..<127 { let e = Self.far(p, pal[j]); if e < d { d = e; best = j } }; near[k] = Int16(best) }
            idx[i] = UInt8(near[k])
        }
        out.append(contentsOf: [0x21, 0xF9, 4, 0x05, UInt8(hundredths & 255), UInt8(hundredths >> 8), 127, 0])
        out.append(contentsOf: [0x2C, 0, 0, 0, 0, UInt8(w & 255), UInt8(w >> 8), UInt8(h & 255), UInt8(h >> 8), 0x86])
        for c in pal { out.append(contentsOf: [UInt8(c.x), UInt8(c.y), UInt8(c.z)]) }
        lzw(px, &idx, keep, pal); first = false
    }
    private mutating func lzw(_ px: [SIMD3<Int32>], _ idx: inout [UInt8], _ keep: [Bool], _ pal: [SIMD3<Int32>]) {
        let clear = 128, end = 129
        var child = [Int16](repeating: -1, count: 4096 * 128), kids = [[UInt8]](repeating: [], count: 4096), next = 130, size = 8, bits: UInt32 = 0, nbits: UInt32 = 0, block = [UInt8]()
        out.append(7)
        func flush(_ d: inout Data) { if !block.isEmpty { d.append(UInt8(block.count)); d.append(contentsOf: block); block.removeAll(keepingCapacity: true) } }
        func put(_ c: Int, _ d: inout Data) {
            bits |= UInt32(c) << nbits; nbits += UInt32(size)
            while nbits >= 8 { block.append(UInt8(bits & 255)); bits >>= 8; nbits -= 8; if block.count == 255 { flush(&d) } }
        }
        put(clear, &out)
        var cur = Int(idx[0]); paint(0, idx[0])
        func paintable(_ i: Int, _ c: UInt8) -> Int32 { c == 127 ? (first ? .max : Self.far(px[i], shown[i])) : Self.far(px[i], pal[Int(c)]) }
        for i in 1..<px.count {
            var c = idx[i], n = child[cur * 128 + Int(c)]
            if n < 0 {
                // A slightly different colour that continues a known run costs nothing.
                var best = loose
                for k in kids[cur] { let e = paintable(i, k); if e < best { best = e; c = k; n = child[cur * 128 + Int(k)] } }
            }
            if n >= 0 { cur = Int(n); paint(i, c); continue }
            put(cur, &out)
            if next < 4096 {
                child[cur * 128 + Int(c)] = Int16(next); kids[cur].append(c); next += 1
                if next - 1 == 1 << size, size < 12 { size += 1 }
            } else {
                put(clear, &out); size = 8; next = 130
                for j in child.indices { child[j] = -1 }; for j in kids.indices { kids[j].removeAll(keepingCapacity: true) }
            }
            cur = Int(c); paint(i, c)
        }
        put(cur, &out); put(end, &out)
        if nbits > 0 { block.append(UInt8(bits & 255)) }
        flush(&out); out.append(0)
        func paint(_ i: Int, _ c: UInt8) { if c != 127 { shown[i] = pal[Int(c)] } }
    }
}

// MARK: Cutting

func pixels(_ i: CGImage, _ w: Int, _ h: Int) -> [SIMD3<Int32>] {
    var raw = [UInt8](repeating: 0, count: w * h * 4)
    let c = CGContext(data: &raw, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.interpolationQuality = .high; c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
    return (0..<(w * h)).map { SIMD3(Int32(raw[$0 * 4]), Int32(raw[$0 * 4 + 1]), Int32(raw[$0 * 4 + 2])) }
}

func cut(_ raw: URL, _ take: Take, _ out: URL) async throws {
    let fps = 30, W = 1440, H = 960, gw = 576, gh = 384, every = 6 // the GIF runs at 5 pictures a second
    let gen = AVAssetImageGenerator(asset: AVURLAsset(url: raw))
    gen.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 60); gen.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 60)
    let mp4 = out.appendingPathComponent("road-tests.mp4"); try? FileManager.default.removeItem(at: mp4)
    let writer = try AVAssetWriter(outputURL: mp4, fileType: .mp4); writer.shouldOptimizeForNetworkUse = true
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: W, AVVideoHeightKey: H,
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 1_150_000, AVVideoMaxKeyFrameIntervalKey: 90, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]])
    let feed = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: W, kCVPixelBufferHeightKey as String: H])
    writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero)
    // The scenes add up to a little over or under a minute: scale them to exactly 60 seconds.
    let k = 60 / take.scenes.reduce(0) { $0 + $1.film }, total = 60 * fps
    var gif = GIF(gw, gh), n = 0, at = 0.0
    for s in take.scenes {
        let len = s.film * k
        while n < total, Double(n) / Double(fps) < at + len {
            let part = (Double(n) / Double(fps) - at) / len, t = s.from + part * (s.to - s.from) - take.start
            let full = try await gen.image(at: CMTime(seconds: max(0, t), preferredTimescale: 600)).image, top = Int((Double(full.height) * take.bar).rounded())
            let img = full.cropping(to: CGRect(x: 0, y: top, width: full.width, height: full.height - top))!
            var pb: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, feed.pixelBufferPool!, &pb)
            CVPixelBufferLockBaseAddress(pb!, [])
            let c = CGContext(data: CVPixelBufferGetBaseAddress(pb!), width: W, height: H, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb!), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            c.interpolationQuality = .high; c.draw(img, in: CGRect(x: 0, y: 0, width: W, height: H))
            CVPixelBufferUnlockBaseAddress(pb!, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            feed.append(pb!, withPresentationTime: CMTime(value: Int64(n), timescale: Int32(fps)))
            if n % every == 0 { gif.add(pixels(img, gw, gh), hundredths: 100 * every / fps) }
            n += 1
        }
        at += len
    }
    input.markAsFinished(); await writer.finishWriting()
    guard writer.status == .completed else { die("Could not write the film: \(String(describing: writer.error))") }
    gif.out.append(0x3B); try gif.out.write(to: out.appendingPathComponent("road-tests.gif"))
}

// MARK: Run

let args = CommandLine.arguments
guard args.count >= 4 else { die("Usage: demo <app executable> <work folder> <output folder> [--cut-only]") }
setvbuf(stdout, nil, _IOLBF, 0)
NSApplication.shared.setActivationPolicy(.prohibited) // connects to the window server, which capture needs
let work = URL(fileURLWithPath: args[2]), out = URL(fileURLWithPath: args[3]), raw = work.appendingPathComponent("raw.mov"), notes = work.appendingPathComponent("take.json")
if !args.contains("--cut-only") {
    guard CGPreflightScreenCaptureAccess() else { die("Allow Screen Recording for this terminal in System Settings, Privacy & Security, then try again.") }
    try? FileManager.default.removeItem(at: raw)
    let app = Process(), pipe = Pipe(); app.executableURL = URL(fileURLWithPath: args[1]); app.standardOutput = pipe
    app.environment = ProcessInfo.processInfo.environment.merging(["NETMETTLE_DEMO": "1"]) { $1 }
    try app.run()
    var rec: Recorder!, bar = 0.0, scenes: [Scene] = [], done = false
    for try await line in pipe.fileHandleForReading.bytes.lines {
        let p = line.split(separator: " ").map(String.init)
        if p.first == "WINDOW" { let w = Int(p[2])! * 2, h = Int(p[3])! * 2; bar = Double(p[4])! / Double(p[3])!; rec = try Recorder(raw, w, h); try await rec.begin(window: Int(p[1])!, w, h); print("Recording") }
        if p.first == "SCENE", p.count == 5 { scenes.append(Scene(name: p[1], from: Double(p[2])!, to: Double(p[3])!, film: Double(p[4])!)); print("  \(p[1])") }
        if p.first == "RESULT" { print("    \(line.dropFirst(7))") }
        if p.first == "DONE" { try await rec.end(); done = true; break }
    }
    guard done, let start = rec.start else { app.terminate(); die("The tour did not finish") }
    try JSONEncoder().encode(Take(start: start, scenes: scenes, bar: bar)).write(to: notes)
}
print("Cutting"); try await cut(raw, JSONDecoder().decode(Take.self, from: Data(contentsOf: notes)), out)
