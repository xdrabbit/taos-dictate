import AVFoundation

/// Records AAC (.m4a) in chunks, each a complete, separately decodable file,
/// so every upload stays well under the server's 4,000,000-byte cap.
/// 32 kbps mono ≈ 240 KB a minute; a 4.5-minute chunk ≈ 1.1 MB.
///
/// The mic stays open for the whole dictation (MicStream) and only the file changes at a cut,
/// so nothing is lost there. A cut waits for a pause: from 20 s before the 4.5-minute mark it
/// takes the first short quiet moment, and cuts regardless 15 s after the mark.
@MainActor
final class ChunkedRecorder {
    typealias Chunk = AudioChunk

    static let chunkSeconds: TimeInterval = {         // 4.5 min, as the web screen
        #if DEBUG
        let t = UserDefaults.standard.double(forKey: "testChunkSeconds")   // RecordingTest only
        if t > 0 { return t }
        #endif
        return 270
    }()
    static let maxSeconds: TimeInterval = 600        // 10:00 hard stop
    private static let lookFrom = chunkSeconds - 20
    private static let cutBy = chunkSeconds + 15
    private static let quietNeeded: TimeInterval = 0.3

    /// A chunk closed while recording continues (an "earlier" chunk).
    var onChunk: ((Chunk) -> Void)?
    /// Recording ended by itself (cap reached, or an interruption) with the final chunk.
    var onAutoStop: ((Chunk?) -> Void)?

    private let mic = MicStream()
    private var writer: AACFileWriter?
    private var floorDb: Float = -50
    private var quiet: TimeInterval = 0
    private(set) var started: Date?

    var elapsed: TimeInterval { started.map { Date().timeIntervalSince($0) } ?? 0 }
    var isRecording: Bool { writer != nil }

    static func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func start() throws {
        floorDb = -50
        quiet = 0
        writer = try AACFileWriter(prefix: "taos", index: 0)
        mic.onBuffer = { [weak self] b in self?.take(b) }
        mic.onLost = { [weak self] in self?.autoStop() }
        do { try mic.start() } catch { writer?.discard(); writer = nil; throw error }
        started = Date()
    }

    /// Stops and returns the last chunk (it may be very short; the job decides).
    @discardableResult
    func stop() -> Chunk? {
        mic.stop()
        let last = writer?.close()
        writer = nil
        started = nil
        return last
    }

    // MARK: Private

    private func autoStop() {
        guard isRecording else { return }
        onAutoStop?(stop())
    }

    private func take(_ b: AVAudioPCMBuffer) {
        guard let w = writer else { return }
        do { try w.write(b) } catch { autoStop(); return }

        let db = MicStream.decibels(b)
        floorDb = db < floorDb ? db : floorDb + (db - floorDb) * 0.01
        let talking = db > max(floorDb + 10, -48)
        quiet = talking ? 0 : quiet + Double(b.frameLength) / MicStream.sampleRate

        if elapsed >= Self.maxSeconds { autoStop(); return }
        let inChunk = w.seconds
        guard inChunk >= Self.cutBy || (inChunk >= Self.lookFrom && quiet >= Self.quietNeeded) else { return }
        let done = w.close()
        do {
            writer = try AACFileWriter(prefix: "taos", index: w.index + 1)
            onChunk?(done)
        } catch {
            // Can't open the next file: end here and send everything so far.
            writer = nil
            onChunk?(done)
            mic.stop(); started = nil
            onAutoStop?(nil)
        }
    }

    enum RecorderError: Error { case couldNotStart }
}
