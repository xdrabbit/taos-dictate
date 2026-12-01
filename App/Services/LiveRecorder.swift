import AVFoundation

/// Listens continuously and hands over the audio in pieces, cut at pauses, so
/// each piece can be subtitled while the room keeps talking.
///
/// It meters the input level and learns the room's noise floor. A piece closes
/// after a pause of `pauseSeconds` once it holds at least `minSpeechSeconds` of
/// speech (only a breath once the piece is past `longPieceSeconds`), or at
/// `maxPieceSeconds` regardless. A stretch with no speech in it is thrown away,
/// never uploaded. The mic stays open the whole time (MicStream) and only the
/// file changes at a cut, so the first word after a pause isn't clipped.
@MainActor
final class LiveRecorder {
    struct Piece { let url: URL; let ms: Int }

    static let pauseSeconds: TimeInterval = 0.8
    /// Non-stop talk (TV, a lecture): past this length, a breath is pause enough.
    static let longPieceSeconds: TimeInterval = 6
    static let breathSeconds: TimeInterval = 0.35
    static let minSpeechSeconds: TimeInterval = 1.0
    static let maxPieceSeconds: TimeInterval = 15
    /// Silence-only stretches are dropped at this length and listening goes on.
    static let maxQuietSeconds: TimeInterval = 30

    var onPiece: ((Piece) -> Void)?
    /// The mic was taken away (a call, Siri) or failed.
    var onInterrupted: (() -> Void)?
    /// 0…1, for the level ring.
    private(set) var level: Float = 0

    private let mic = MicStream()
    private var writer: AACFileWriter?
    private var speech: TimeInterval = 0
    private var quietRun: TimeInterval = 0
    private var floorDb: Float = -50

    var isListening: Bool { writer != nil }

    func start() throws {
        floorDb = -50
        try beginPiece()
        mic.onBuffer = { [weak self] b in self?.take(b) }
        mic.onLost = { [weak self] in
            guard let self, self.isListening else { return }
            self.stop(); self.onInterrupted?()
        }
        do { try mic.start() } catch { writer?.discard(); writer = nil; throw error }
    }

    /// Stops listening; the last piece goes out (synchronously) if it held speech.
    func stop() {
        mic.stop()
        closePiece(send: speech >= 0.4)
        writer = nil
        level = 0
    }

    // MARK: Private

    private func take(_ b: AVAudioPCMBuffer) {
        guard let w = writer else { return }
        do { try w.write(b) } catch { stop(); onInterrupted?(); return }

        let db = MicStream.decibels(b)
        // The floor follows quiet quickly and loud slowly, so talk does not
        // raise it but a noisier room does over a few seconds.
        floorDb = db < floorDb ? db : floorDb + (db - floorDb) * 0.01
        let talking = db > max(floorDb + 10, -48)
        level = max(0, min(1, (db + 50) / 50))

        let step = Double(b.frameLength) / MicStream.sampleRate
        if talking { speech += step; quietRun = 0 } else { quietRun += step }
        let length = w.seconds

        let pause = length >= Self.longPieceSeconds ? Self.breathSeconds : Self.pauseSeconds
        if speech >= Self.minSpeechSeconds && quietRun >= pause {
            cut(send: true)
        } else if length >= Self.maxPieceSeconds && speech > 0.4 {
            cut(send: true)
        } else if speech < 0.4 && length >= Self.maxQuietSeconds {
            cut(send: false)
        }
    }

    private func cut(send: Bool) {
        closePiece(send: send)
        do { try beginPiece() } catch { stop(); onInterrupted?() }
    }

    private func beginPiece() throws {
        writer = try AACFileWriter(prefix: "taos-live")
        speech = 0
        quietRun = 0
    }

    private func closePiece(send: Bool) {
        guard let w = writer else { return }
        writer = nil
        let c = w.close()
        if send && c.ms > 0 { onPiece?(Piece(url: c.url, ms: c.ms)) } else { try? FileManager.default.removeItem(at: c.url) }
    }
}
