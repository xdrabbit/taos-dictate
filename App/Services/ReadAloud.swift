import AVFoundation
import SwiftUI

/// Reads text out loud with the TAOS voice (POST /api/tts on taoslite.com, the same
/// service the website uses; no speech code in the app). Long text goes up in
/// sentence-sized pieces so the first words play quickly; the next piece is
/// fetched while the current one plays.
@MainActor
final class ReadAloud: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = ReadAloud()

    /// Set by RootView once signed in.
    var api: DictateAPI?

    /// What is playing (the text it was asked to read), and whether it is still loading.
    @Published private(set) var playing: String? {
        didSet {
            // The keyboard shows ▶︎/■ from this.
            KeyboardBridge.readPlaying = playing != nil
            DarwinNotify.post(KeyboardBridge.Note.state)
        }
    }
    @Published private(set) var loading = false
    @Published private(set) var error: String?

    private var player: AVAudioPlayer?
    private var queue: [String] = []
    private var lang: String?
    private var next: Task<Data, Error>?
    private var run = 0

    /// Tap once to read, again to stop.
    func toggle(_ text: String, lang: String?) {
        if playing == text { stop(); return }
        start(text, lang: lang)
    }

    func stop() {
        run += 1
        next?.cancel(); next = nil
        player?.stop(); player = nil
        queue = []
        if playing != nil { playing = nil }
        loading = false
        // The keyboard session owns the audio session while it's open; leave it be.
        if !KeyboardSession.shared.isOpen {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func start(_ text: String, lang: String?) {
        stop()
        guard let api, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        // While the keyboard session is open it already holds a playAndRecord session
        // (and must keep its microphone); play through that. Otherwise set up playback.
        if !KeyboardSession.shared.isOpen {
            do {
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
                try AVAudioSession.sharedInstance().setActive(true)
            } catch {
                self.error = L("error.playback"); return
            }
        }
        error = nil
        playing = text
        self.lang = lang
        queue = Self.pieces(text)
        let first = queue.removeFirst()
        let myRun = run
        loading = true
        let fetch = Task { try await api.speech(text: first, lang: lang) }
        Task { await self.play(fetch, run: myRun) }
    }

    private func play(_ fetch: Task<Data, Error>, run myRun: Int) async {
        do {
            let data = try await fetch.value
            guard myRun == run else { return }
            loading = false
            let p = try AVAudioPlayer(data: data)
            p.delegate = self
            player = p
            p.play()
            // Fetch the next piece while this one plays.
            if !queue.isEmpty, let api {
                let piece = queue.removeFirst(), lang = self.lang
                next = Task { try await api.speech(text: piece, lang: lang) }
            } else {
                next = nil
            }
        } catch is CancellationError {
        } catch {
            guard myRun == run else { return }
            stop()
            self.error = (error as? DictateError)?.errorDescription ?? L("error.playback")
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            if let next = self.next {
                self.loading = true
                await self.play(next, run: self.run)
            } else {
                self.stop()
            }
        }
    }

    /// Sentence-sized pieces of at most ~600 characters, so each comes back fast.
    static func pieces(_ text: String, max: Int = 600) -> [String] {
        var out: [String] = [], current = ""
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { s, _, _, _ in
            guard let s else { return }
            if current.count + s.count > max, !current.isEmpty {
                out.append(current.trimmingCharacters(in: .whitespacesAndNewlines)); current = ""
            }
            current += s
            while current.count > max { // one very long "sentence"
                let cut = current.index(current.startIndex, offsetBy: max)
                out.append(String(current[..<cut])); current = String(current[cut...])
            }
        }
        let rest = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rest.isEmpty { out.append(rest) }
        return out.isEmpty ? [text] : out
    }
}

/// 🔊 — reads `text` aloud; tap again to stop.
struct ReadAloudButton: View {
    let text: String
    let lang: String?
    @ObservedObject private var reader = ReadAloud.shared

    var body: some View {
        let active = reader.playing == text
        Button { reader.toggle(text, lang: lang) } label: {
            Group {
                if active && reader.loading { ProgressView().tint(.white) }
                else { Image(systemName: active ? "stop.fill" : "speaker.wave.2.fill") }
            }
            .frame(width: 30)
        }
        .buttonStyle(BigButton(color: active ? .taosAccent : .secondary))
        .frame(width: 64)
        .accessibilityLabel(L(active ? "read.stop" : "read.aloud"))
    }
}
