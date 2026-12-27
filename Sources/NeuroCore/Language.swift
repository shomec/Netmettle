import Foundation

public enum Intent: Int, CaseIterable, Sendable {
    case go, stop, faster, slower, left, right, center, none
    public var title: String { ["Go", "Stop", "Speed up", "Slow down", "Move left", "Move right", "Centre", "Not a command"][rawValue] }
    /// How the command changes the car's goal.
    public func apply(_ g: Goal) -> Goal {
        var g = g
        switch self {
        case .go: g.speed = 1
        case .stop: g.speed = 0
        case .faster: g.speed = min(1, g.speed + 0.3)
        case .slower: g.speed = max(0.3, g.speed - 0.3)
        case .left: g.lane = max(-1, g.lane - 1)
        case .right: g.lane = min(1, g.lane + 1)
        case .center: g.lane = 0
        case .none: break
        }
        return g
    }
}

/// A small invented command language. Training and test sentences use separate phrase lists.
public enum Language {
    static let T = 14
    static let train: [[String]] = [
        ["go", "start driving", "drive on", "get going", "keep moving", "start moving", "move ahead", "set off", "drive ahead"],
        ["stop", "stop the car", "pull over", "halt", "come to a stop", "stop moving", "park here", "brake hard", "stop driving"],
        ["speed up", "go faster", "drive faster", "pick up the pace", "accelerate", "more speed", "hurry up", "move faster"],
        ["slow down", "go slower", "drive slower", "ease off", "reduce speed", "less speed", "take it easy", "move slower"],
        ["go left", "move left", "steer left", "take the left lane", "keep left", "shift to the left", "left side",
         "turn left", "turn left at the intersection", "take the next left"],
        ["go right", "move right", "steer right", "take the right lane", "keep right", "shift to the right", "right side",
         "turn right", "turn right at the intersection", "take the next right"],
        ["go to the middle", "stay in the middle", "take the centre lane", "move to the centre", "centre the car", "back to the middle", "keep to the centre"],
        ["the weather is nice", "what time is it", "play some music", "i like this road", "how far is the city", "tell me a story",
         "that is the right answer", "who left the door open", "what is the speed of light", "the show will go on", "we had to stop for food last week", "is the car new"],
    ]
    static let test: [[String]] = [
        ["get moving", "start the car", "drive", "go ahead", "keep driving", "keep going"],
        ["halt the car", "park the car", "stop here", "pull over here", "come to a halt", "brake"],
        ["hurry", "more pace", "pick up speed", "speed the car up", "get faster", "go a bit faster"],
        ["ease off the speed", "reduce the pace", "slow the car down", "get slower", "less pace", "go a bit slower"],
        ["left lane", "drive to the left", "move to the left side", "shift left", "take the left side", "steer to the left", "turn to the left", "go left at the intersection", "turn left at the next intersection"],
        ["right lane", "drive to the right", "move to the right side", "shift right", "take the right side", "steer to the right", "turn to the right", "go right at the intersection", "turn right at the next intersection"],
        ["middle lane", "steer to the middle", "drive in the centre", "centre lane", "shift to the centre", "back to the centre"],
        ["what is the time", "i like this music", "is the city far", "the road is nice", "the answer is right", "who left the car here", "we had food in the city", "is it time to stop for food"],
    ]
    static let before = ["", "", "", "please", "hey car", "ok", "robot", "could you", "now", "hey robot please", "ok car"]
    static let after = ["", "", "", "please", "now", "thanks", "right now", "right away", "for me", "a bit", "ok"]
    static let fillers = ["um", "uh", "like", "well", "so"]
    static let joins = ["do not", "not", "never", "instead", "of", "but", "then", "bit"]

    public static let conditions: [(id: String, title: String, symbol: String, detail: String)] = [
        ("familiar", "Familiar phrases", "text.bubble.fill", "Wording seen in training, new combinations"),
        ("rephrased", "New wording", "text.magnifyingglass", "Phrases never seen in training"),
        ("noisy", "Noisy speech", "waveform", "Fillers, lost words and swapped words"),
        ("negated", "Corrections", "arrow.triangle.branch", "“Do not go left, go right.” Word order decides the answer"),
    ]

    static let vocab: [String: Int32] = {
        var words = Set<String>()
        for l in train + test + [before, after, fillers, joins] { for p in l { for w in p.split(separator: " ") { words.insert(String(w)) } } }
        return Dictionary(uniqueKeysWithValues: words.sorted().enumerated().map { ($1, Int32($0 + 2)) }) // 0 pad, 1 unknown
    }()
    static let shape = TaskShape(input: .tokens(vocab: vocab.count + 2), T: T, outputs: Intent.allCases.count, readout: .classification)

    static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "don't", with: "do not")
            .replacingOccurrences(of: "center", with: "centre")
            .split { !$0.isLetter }.map(String.init)
    }
    static func encode(_ w: [String]) -> [Int32] {
        let ids = w.suffix(T).map { vocab[$0] ?? 1 }
        return [Int32](repeating: 0, count: T - ids.count) + ids
    }
    public static func unknownWords(_ text: String) -> [String] { words(text).filter { vocab[$0] == nil } }

    static func contrast(_ rng: inout RNG, _ lists: [[String]]) -> (String, Int) {
        let a = rng.int(7)
        var b = rng.int(6); if b >= a { b += 1 }
        let x = rng.pick(lists[a]), y = rng.pick(lists[b]) // y is what the speaker wants
        switch rng.int(5) {
        case 0: return ("do not \(x) \(y)", b)
        case 1: return ("\(y) do not \(x)", b)
        case 2: return ("\(y) instead of \(x)", b)
        case 3: return ("never \(x) but \(y)", b)
        default: return ("do not \(x) \(y) instead", b)
        }
    }
    /// Which phrase lists sentences come from. Tuning holds back every fourth training phrase
    /// and scores on those, so the test phrases play no part in choosing settings.
    enum Phrases { case normal, tuneTrain, tuneScore }
    private static let kept = train.map { l in l.enumerated().filter { $0.offset % 4 != 3 }.map(\.element) }
    private static let held = train.map { l in l.enumerated().filter { $0.offset % 4 == 3 }.map(\.element) }

    static func sentence(_ rng: inout RNG, _ kind: String, _ from: Phrases = .normal) -> ([String], Int) {
        let known = from == .normal ? train : from == .tuneTrain ? kept : held, new = from == .normal ? test : known
        if kind == "negated" { let (t, y) = contrast(&rng, known); return (words(t), y) }
        let y = rng.int(8), core = rng.pick((kind == "rephrased" || kind == "noisy" && rng.chance(0.3) ? new : known)[y])
        var w = words(y == 7 ? core : "\(rng.pick(before)) \(core) \(rng.pick(after))")
        if kind == "noisy" {
            if w.count > 3 { w.remove(at: rng.int(w.count)) }
            for _ in 0..<(1 + rng.int(3)) { w.insert(rng.pick(fillers), at: rng.int(w.count + 1)) }
            if w.count > 2, rng.chance(0.4) { let i = rng.int(w.count - 1); w.swapAt(i, i + 1) }
        }
        return (w, y)
    }

    static func fit(_ m: SeqModel, rate: Float, steps: Int, tuning: Bool, rng: inout RNG, cancel: () -> Bool, report: StepReport) {
        let opt = Adam(m.params), B = 48
        for s in 0..<steps {
            if cancel() { return }
            var ids = [Int32](), y = [Int32]()
            for _ in 0..<B {
                let r = rng.uniform()
                // Training noise only ever uses training phrases.
                var (w, label) = sentence(&rng, r < 0.4 ? "negated" : "familiar", tuning ? .tuneTrain : .normal)
                if r > 0.75 {
                    for _ in 0..<(1 + rng.int(2)) { w.insert(rng.pick(fillers), at: rng.int(w.count + 1)) }
                    if w.count > 3, rng.chance(0.3) { w.remove(at: rng.int(w.count)) }
                }
                ids += encode(w).map { $0 > 1 && rng.chance(0.03) ? 1 : $0 }
                y.append(Int32(label))
            }
            opt.zero()
            let tape = Tape(recording: true)
            let loss = tape.seedCrossEntropy(m.forward(SeqBatch(B: B, tokens: ids), tape), y)
            tape.backward()
            opt.step(lr: rate * Trainer.schedule(s, steps))
            report(s + 1, steps, loss)
        }
    }

    /// Accuracy in percent on each of `folds` fixed blocks of unseen sentences.
    static func score(_ m: SeqModel, kind: String, folds: Int, tuning: Bool = false) -> [Double] {
        var rng = RNG((tuning ? 4000 : 9000) + kind.count)
        return (0..<folds).map { _ in
            var ids = [Int32](), y = [Int]()
            for _ in 0..<120 { let (w, l) = sentence(&rng, kind, tuning ? .tuneScore : .normal); ids += encode(w); y.append(l) }
            let p = m.forward(SeqBatch(B: 120, tokens: ids), Tape(recording: false))
            var ok = 0
            for i in 0..<120 { let row = (0..<8).map { p.d[i*8+$0] }; if row.firstIndex(of: row.max()!)! == y[i] { ok += 1 } }
            return Double(ok) / 1.2
        }
    }

    public static func classify(_ text: String, _ m: SeqModel) -> [Float] {
        let p = m.forward(SeqBatch(B: 1, tokens: encode(words(text))), Tape(recording: false))
        softmaxRow(p.d, p.c)
        return p.array
    }
    public static func example(_ kind: String, seed: Int) -> String { var r = RNG(seed); return sentence(&r, kind).0.joined(separator: " ") }
}
