import UIKit

/// Swipe typing: turns a finger's path over the letter keys into words (Tom, 2026-12-12).
///
/// Apple gives custom keyboards no swipe API, so this is ours. Candidate words come from Apple's
/// spell checker: its completions for the first two or three letters the path passes, which it
/// returns most likely first, in both of the user's languages, accents included. Each candidate is
/// scored by how close its shape on the keyboard is to the path, and by how common it is.
/// Words picked from the alternatives are remembered on this device and win next time.
@MainActor
final class SwipeDecoder {
    struct Layout {
        var centers: [Character: CGPoint]
        var keyWidth: CGFloat
    }

    /// Knobs, for tuning by hand.
    struct Tuning {
        /// How far (in key widths) a key may be from the path and still count as passed.
        var nearKey: CGFloat = 0.75
        /// How far every letter of a word may be from the path.
        var letterSlack: CGFloat = 1.05
        /// Weight of "how common" against "how close the shape is".
        var commonWeight: CGFloat = 0.12
        /// Extra rank for words only found from a three-letter start (they're rarer).
        var deepRank: Int = 6
        /// How much a learned word is helped.
        var learnedBonus: CGFloat = 0.35
        /// Time allowed for asking the spell checker, per swipe.
        var budget: CFTimeInterval = 0.15
    }
    var tuning = Tuning()

    private let checker = UITextChecker()
    private var cache: [String: [String]] = [:]
    private let store = UserDefaults.standard
    private let learnedKey = "swipe.learned"
    private lazy var learned: [String: Int] = store.dictionary(forKey: learnedKey) as? [String: Int] ?? [:]

    /// The first spell-checker call is slow (~200 ms); make it before the first swipe.
    func warmUp(languages: [String]) {
        for d in dictionaries(languages) { _ = completions("th", d) }
    }

    /// A word picked from the alternatives: it ranks higher from now on. Kept on this device only.
    func learn(_ word: String) {
        let w = word.lowercased()
        learned[w, default: 0] += 1
        if learned.count > 500 {
            learned = Dictionary(uniqueKeysWithValues: learned.sorted { $0.value > $1.value }.prefix(400).map { ($0.key, $0.value) })
        }
        store.set(learned, forKey: learnedKey)
    }

    /// Up to `limit` words for the path, best first. Lowercase, as the dictionary has them.
    func decode(path raw: [CGPoint], layout: Layout, languages: [String], limit: Int = 3) -> [String] {
        let kw = layout.keyWidth
        guard raw.count >= 2, kw > 0, let first = raw.first, let last = raw.last else { return [] }
        let user = Self.resample(raw, 32)
        let dense = Self.resample(raw, 80)
        let pathLen = Self.length(raw)

        let starts = nearest(first, layout, count: 2, within: 1.3 * kw)
        let ends = Set(nearest(last, layout, count: 3, within: 1.3 * kw))
        guard !starts.isEmpty, !ends.isEmpty else { return [] }

        // Keys the path passes near, in the order it first reaches them.
        var passed: [(key: Character, at: Int)] = []
        for (i, p) in dense.enumerated() {
            for (c, center) in layout.centers where Self.dist(p, center) < tuning.nearKey * kw {
                if !passed.contains(where: { $0.key == c }) { passed.append((c, i)) }
            }
        }

        // Candidate words: completions for two-letter, then three-letter, starts along the path.
        let dicts = dictionaries(languages)
        var rank: [String: Int] = [:]
        func add(_ words: [String], offset: Int) {
            for (i, w) in words.enumerated() { rank[w] = min(rank[w] ?? .max, i + offset) }
        }
        let t0 = CFAbsoluteTimeGetCurrent()
        var twos: [(prefix: String, at: Int)] = []
        for s in starts {
            for (c, at) in passed {
                if CFAbsoluteTimeGetCurrent() - t0 > tuning.budget { break }
                let p = String([s, c])
                twos.append((p, at))
                for d in dicts {
                    add(completions(p, d), offset: 0)
                    if isWord(p, d) { add([p], offset: 0) }
                }
            }
        }
        // Three letters, while there's time: the third key comes after the second on the path.
        outer: for (p, at) in twos {
            for (c, at3) in passed where at3 >= at {
                if CFAbsoluteTimeGetCurrent() - t0 > tuning.budget { break outer }
                let p3 = p + String(c)
                for d in dicts {
                    add(completions(p3, d), offset: tuning.deepRank)
                    if isWord(p3, d) { add([p3], offset: 0) }
                }
            }
        }
        for (w, _) in learned { if let f = Self.fold(w)?.first, starts.contains(f) { add([w], offset: 0) } }

        // Score each by shape, commonness and what this person has picked before.
        var scored: [(word: String, score: CGFloat)] = []
        for (word, r) in rank {
            guard let letters = Self.fold(word), letters.count >= 2,
                  let end = letters.last, ends.contains(end) else { continue }
            var keys: [CGPoint] = []
            var ok = true
            for c in letters {
                guard let center = layout.centers[c] else { ok = false; break }
                if keys.last != center { keys.append(center) }
            }
            guard ok else { continue }
            // Every letter near the path.
            guard keys.allSatisfy({ k in dense.contains { Self.dist($0, k) < tuning.letterSlack * kw } }) else { continue }
            let ideal = keys.count == 1 ? [keys[0], keys[0]] : keys
            let idealLen = Self.length(ideal)
            let ratio = pathLen / max(idealLen, 0.6 * kw)
            guard ratio > 0.45, ratio < 2.3 else { continue }
            let shape = zip(Self.resample(ideal, 32), user).map { Self.dist($0, $1) }.reduce(0, +) / 32 / kw
            let common = tuning.commonWeight * log(1 + CGFloat(r))
            let bonus = tuning.learnedBonus * min(CGFloat(learned[word.lowercased()] ?? 0), 3) / 3
            scored.append((word, shape + common - bonus))
        }
        scored.sort { $0.score < $1.score }
        var out: [String] = []
        for s in scored where !out.contains(where: { $0.lowercased() == s.word.lowercased() }) {
            out.append(s.word)
            if out.count == limit { break }
        }
        return out
    }

    // MARK: Spell checker

    private func dictionaries(_ codes: [String]) -> [String] {
        var seen: [String] = []
        for code in codes {
            if let d = UITextChecker.availableLanguages.first(where: { $0.hasPrefix(code) }), !seen.contains(d) { seen.append(d) }
        }
        return seen
    }

    private func completions(_ prefix: String, _ language: String) -> [String] {
        let key = language + ":" + prefix
        if let hit = cache[key] { return hit }
        let r = checker.completions(forPartialWordRange: NSRange(location: 0, length: (prefix as NSString).length),
                                    in: prefix, language: language) ?? []
        if cache.count > 3000 { cache.removeAll() }
        cache[key] = r
        return r
    }

    private func isWord(_ w: String, _ language: String) -> Bool {
        checker.rangeOfMisspelledWord(in: w, range: NSRange(location: 0, length: (w as NSString).length),
                                      startingAt: 0, wrap: false, language: language).location == NSNotFound
    }

    // MARK: Geometry

    private func nearest(_ p: CGPoint, _ layout: Layout, count: Int, within r: CGFloat) -> [Character] {
        layout.centers.map { ($0.key, Self.dist(p, $0.value)) }
            .filter { $0.1 < r }.sorted { $0.1 < $1.1 }.prefix(count).map(\.0)
    }

    /// The letters as they sit on the keys: lowercase, accents off (ñ is its own key), apostrophes
    /// and hyphens skipped. Nil if a letter has no key.
    static func fold(_ word: String) -> [Character]? {
        var out: [Character] = []
        for ch in word.lowercased() {
            if ch == "ñ" { out.append(ch); continue }
            if ch == "'" || ch == "’" || ch == "-" { continue }
            let base = String(ch).folding(options: .diacriticInsensitive, locale: nil)
            guard base.count == 1, let b = base.first, b.isLetter else { return nil }
            out.append(b)
        }
        return out
    }

    static func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    static func length(_ pts: [CGPoint]) -> CGFloat {
        zip(pts, pts.dropFirst()).map { dist($0, $1) }.reduce(0, +)
    }

    /// `n` points evenly spaced along the path.
    static func resample(_ pts: [CGPoint], _ n: Int) -> [CGPoint] {
        guard let first = pts.first else { return [] }
        let total = length(pts)
        guard total > 0, pts.count > 1 else { return Array(repeating: first, count: n) }
        let step = total / CGFloat(n - 1)
        var out = [first]
        var prev = first
        var carried: CGFloat = 0
        var i = 1
        while i < pts.count && out.count < n {
            let next = pts[i]
            let d = dist(prev, next)
            if carried + d >= step, d > 0 {
                let t = (step - carried) / d
                let q = CGPoint(x: prev.x + t * (next.x - prev.x), y: prev.y + t * (next.y - prev.y))
                out.append(q)
                prev = q
                carried = 0
            } else {
                carried += d
                prev = next
                i += 1
            }
        }
        while out.count < n { out.append(pts[pts.count - 1]) }
        return out
    }
}

#if DEBUG
/// Self-test, from the app with -swipeTest: a wobbly path through each word's keys, like a finger,
/// and where the word lands in the guesses. Prints to the console.
@MainActor
enum SwipeSelfTest {
    static let words: [(String, [String])] = [
        ("en", ["the", "hello", "thanks", "love", "you", "going", "home", "tomorrow", "morning", "because",
                "people", "think", "really", "what", "where", "today", "great", "coming", "dinner", "sorry",
                "and", "for", "with", "this", "good", "night", "work", "want", "know", "time"]),
        ("es", ["hola", "gracias", "mañana", "quiero", "bien", "cuando", "porque", "también", "amor", "casa",
                "tiempo", "ahora", "nada", "bueno", "noche", "contigo", "siempre", "mucho", "gente", "trabajo",
                "que", "para", "como", "pero", "todo", "estoy", "vamos", "hoy", "donde", "corazón"]),
    ]

    static func run() {
        let keys = LetterKeys(globe: UIButton())
        keys.frame = CGRect(x: 0, y: 0, width: 382, height: 216)
        keys.setNeedsLayout()
        keys.layoutIfNeeded()
        let layout = keys.swipeLayout()
        let d = SwipeDecoder()
        d.warmUp(languages: ["en", "es"])
        var rng = SystemRandomNumberGenerator()
        for wobble in [0.15, 0.3] as [CGFloat] {
            var first = 0, top3 = 0, total = 0
            var slowest: CFTimeInterval = 0
            var misses: [String] = []
            for (lang, list) in words {
                for w in list {
                    let path = fingerPath(w, layout, wobble: wobble, rng: &rng)
                    let t = CFAbsoluteTimeGetCurrent()
                    let got = d.decode(path: path, layout: layout, languages: lang == "en" ? ["en", "es"] : ["es", "en"])
                    slowest = max(slowest, CFAbsoluteTimeGetCurrent() - t)
                    total += 1
                    if got.first == w { first += 1 }
                    if got.contains(w) { top3 += 1 } else { misses.append("\(w)→\(got.joined(separator: "/"))") }
                }
            }
            print("[swipe-test] wobble \(wobble): first \(first)/\(total), top3 \(top3)/\(total), slowest \(Int(slowest * 1000)) ms")
            print("[swipe-test] misses: \(misses.joined(separator: "  "))")
        }
    }

    private static func fingerPath(_ w: String, _ layout: SwipeDecoder.Layout, wobble: CGFloat,
                                    rng: inout SystemRandomNumberGenerator) -> [CGPoint] {
        let kw = layout.keyWidth
        let pts = (SwipeDecoder.fold(w) ?? []).compactMap { layout.centers[$0] }.map {
            CGPoint(x: $0.x + .random(in: -wobble...wobble, using: &rng) * kw,
                    y: $0.y + .random(in: -wobble...wobble, using: &rng) * kw)
        }
        // Points every few pixels between the keys, as touches arrive.
        var out: [CGPoint] = []
        for (a, b) in zip(pts, pts.dropFirst()) {
            let n = max(Int(SwipeDecoder.dist(a, b) / 6), 1)
            for i in 0..<n { let t = CGFloat(i) / CGFloat(n); out.append(CGPoint(x: a.x + t * (b.x - a.x), y: a.y + t * (b.y - a.y))) }
        }
        if let l = pts.last { out.append(l) }
        return out
    }
}
#endif
