import Foundation

/// Rewriting the last dictation in place (2026-12-06): tap the language or style pill right
/// after a dictation and the keyboard swaps the text it just typed for the new version.
enum Rewrite {
    /// Whether the text right before the cursor is still exactly what we typed, so deleting
    /// that many characters removes only our words and none of the user's.
    ///
    /// iOS often shows a keyboard only the current paragraph. When all it shows is the end of
    /// what we typed, starting right after a line break inside our text, it is still only ours.
    /// A window cut anywhere else can't be told apart from the user deleting the start of our
    /// text, so then we don't touch it.
    static func canReplace(before: String, typed: String) -> Bool {
        guard !typed.isEmpty, !before.isEmpty else { return false }
        if before.hasSuffix(typed) { return true }
        guard typed.hasSuffix(before) else { return false }
        let start = typed.index(typed.endIndex, offsetBy: -before.count)
        return start > typed.startIndex && typed[typed.index(before: start)].isNewline
    }
}
