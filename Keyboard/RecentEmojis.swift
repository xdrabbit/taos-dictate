import Foundation

/// The emojis this person actually uses, most recent first, for the keyboard's quick row.
/// Learned from what they type (the text before the cursor when the TAOS keyboard comes up,
/// which includes emojis typed on Apple's emoji keyboard), from quick-row taps and from
/// dictations. Only the emojis are kept, on this device, in the keyboard's own defaults.
enum RecentEmojis {
    static let limit = 10
    private static let key = "taos.kb.recentEmojis"
    private static let starters = ["👍", "❤️", "😂", "🙏", "😘", "🥰", "😊", "🎉"]

    static var list: [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? starters
    }

    /// Moves each emoji in `text` to the front, in reading order, so the last one used
    /// ends up first. The oldest fall off past `limit`.
    static func learn(from text: String) {
        let found = emojis(in: text)
        guard !found.isEmpty else { return }
        var l = list
        for e in found {
            l.removeAll { $0 == e }
            l.insert(e, at: 0)
        }
        let new = Array(l.prefix(limit))
        if new != list { UserDefaults.standard.set(new, forKey: key) }
    }

    static func emojis(in text: String) -> [String] {
        text.filter(\.isEmoji).map(String.init)
    }
}

extension Character {
    /// Shown as an emoji: either emoji by default (😂), or a text symbol made into one
    /// with a variation selector or joiner (❤️, 1️⃣, 👍🏽). Plain digits and # are not.
    var isEmoji: Bool {
        guard let first = unicodeScalars.first else { return false }
        return first.properties.isEmojiPresentation
            || (first.properties.isEmoji && unicodeScalars.count > 1)
    }
}
