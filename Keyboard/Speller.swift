import UIKit

/// Suggestions and careful autocorrect from Apple's spell checker, in both of the user's languages.
/// Only sure fixes are made on their own; everything else is offered for a tap.
@MainActor
final class Speller {
    private let checker = UITextChecker()
    /// Words never to correct: Our words, the user's contacts and shortcuts, and undone corrections.
    var known: Set<String> = []

    private func dictionaries(_ codes: [String]) -> [String] {
        codes.compactMap { code in UITextChecker.availableLanguages.first { $0.hasPrefix(code) } }
    }

    /// Up to three suggestions for a word that is misspelled in every one of `languages`
    /// (none if it's right in any), and the one safe enough to put in without asking.
    func check(_ word: String, languages: [String]) -> (suggestions: [String], sure: String?) {
        guard word.count >= 3, word.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" }),
              !known.contains(word.lowercased()) else { return ([], nil) }
        let dicts = dictionaries(languages)
        guard !dicts.isEmpty else { return ([], nil) }
        let lower = word.lowercased()
        let range = NSRange(location: 0, length: (lower as NSString).length)
        for d in dicts where checker.rangeOfMisspelledWord(in: lower, range: range, startingAt: 0, wrap: false, language: d).location == NSNotFound {
            return ([], nil)
        }
        var all: [String] = [], sure: String?
        for d in dicts {
            let guesses = checker.guesses(forWordRange: range, in: lower, language: d) ?? []
            if sure == nil { sure = Self.sureFix(lower, guesses) }
            all += guesses.prefix(3).filter { !all.contains($0) }
        }
        if let s = sure { all.removeAll { $0 == s }; all.insert(s, at: 0) }
        let cased = { (g: String) in word.first!.isUppercase ? g.prefix(1).uppercased() + g.dropFirst() : g }
        // A capital inside the word, or all capitals: it's a name or deliberate.
        let deliberate = word.dropFirst().contains(where: \.isUppercase)
        return (all.prefix(3).map(cased), deliberate ? nil : sure.map(cased))
    }

    /// Missing accents, two swapped letters, or the only guess one letter away in a longer word.
    static func sureFix(_ word: String, _ guesses: [String]) -> String? {
        let plain = { (s: String) in s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil) }
        let accents = guesses.filter { plain($0) == plain(word) }
        if accents.count == 1 { return accents[0] }
        if accents.count > 1 { return nil }
        let swaps = guesses.filter { isSwap(word, $0) }
        if swaps.count == 1 { return swaps[0] }
        let close = guesses.filter { distance(word, $0) == 1 }
        return word.count >= 5 && guesses.count == 1 ? close.first : nil
    }

    private static func isSwap(_ a: String, _ b: String) -> Bool {
        let x = Array(a), y = Array(b)
        guard x.count == y.count else { return false }
        let d = x.indices.filter { x[$0] != y[$0] }
        return d.count == 2 && d[1] == d[0] + 1 && x[d[0]] == y[d[1]] && x[d[1]] == y[d[0]]
    }

    private static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        var row = Array(0...y.count)
        for i in x.indices {
            var diag = row[0]; row[0] = i + 1
            for j in y.indices {
                let up = row[j + 1]
                row[j + 1] = min(up + 1, row[j] + 1, diag + (x[i] == y[j] ? 0 : 1))
                diag = up
            }
        }
        return row[y.count]
    }
}
