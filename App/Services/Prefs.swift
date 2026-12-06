import Foundation

/// Last style, languages and tab. Style and languages live in the App Group
/// (SharedPrefs) so the keyboard uses the same choices; the tab is app-only.
enum Prefs {
    static var style: DictateStyle {
        get { DictateStyle(rawValue: SharedPrefs.style) ?? .professional }
        set { SharedPrefs.style = newValue.rawValue }
    }
    static var myLanguage: String {
        get { SharedPrefs.myLanguage }
        set { SharedPrefs.myLanguage = newValue }
    }
    static var otherLanguage: String {
        get { SharedPrefs.otherLanguage }
        set { SharedPrefs.otherLanguage = newValue }
    }
    static var target: String? {
        get { SharedPrefs.target }
        set { SharedPrefs.target = newValue }
    }
    static var format: DictateFormat {
        get { DictateFormat(rawValue: UserDefaults.standard.string(forKey: "taos.dictate.format") ?? "") ?? .text }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "taos.dictate.format") }
    }
    /// Under a translation, what was said, smaller (Speak and Live). On unless turned off.
    static let showSaidKey = "taos.dictate.show_said"
    static var showSaid: Bool {
        UserDefaults.standard.object(forKey: showSaidKey) == nil ? true : UserDefaults.standard.bool(forKey: showSaidKey)
    }
    static var tab: String {
        get { UserDefaults.standard.string(forKey: "taos.dictate.mode") ?? "speak" }
        set { UserDefaults.standard.set(newValue, forKey: "taos.dictate.mode") }
    }
}
