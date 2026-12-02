#if os(iOS)
import Foundation

/// The keyboard's current dictation, kept in the App Group until its text is typed. If the
/// keyboard closes mid-sentence, a call cuts in, or sending fails, the words can still be
/// inserted later. Replaced by the next dictation; gone after an hour or on sign-out.
struct PendingDictation: Codable {
    var date = Date()
    var source: String
    var style: String
    var target: String?
    /// Already written up, but the field it belonged to had gone.
    var text: String?

    private static let key = "kb.pending"
    static let minimumBytes = Int(0.6 * 32_000)

    /// 16 kHz mono Int16, appended as it is heard.
    static var pcmURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: TaosConfig.appGroup)?
            .appendingPathComponent("kb-dictation.pcm")
    }

    static func current() -> PendingDictation? {
        guard let d = KeyboardBridge.defaults?.data(forKey: key),
              let p = try? JSONDecoder().decode(PendingDictation.self, from: d) else { return nil }
        let bytes = pcmURL.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? Int } ?? 0
        guard Date().timeIntervalSince(p.date) < 3600, p.text != nil || bytes >= minimumBytes else {
            clear()
            return nil
        }
        return p
    }

    func save() { KeyboardBridge.defaults?.set(try? JSONEncoder().encode(self), forKey: Self.key) }

    static func clear() {
        KeyboardBridge.defaults?.removeObject(forKey: key)
        if let u = pcmURL { try? FileManager.default.removeItem(at: u) }
    }
}
#endif
