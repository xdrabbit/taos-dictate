import AVFoundation

/// The microphone, kept open for a whole dictation or Live session, delivering 16 kHz mono
/// buffers on the main actor. Recorders write those buffers into one file after another
/// (`AACFileWriter`) and swap files at a cut, instead of stopping and restarting a recorder:
/// a recorder starting up loses its first fraction of a second, and the words in it.
@MainActor
final class MicStream {
    nonisolated(unsafe) static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000,
                                                          channels: 1, interleaved: false)!
    static var sampleRate: Double { format.sampleRate }

    var onBuffer: ((AVAudioPCMBuffer) -> Void)?
    /// The mic was taken away (a call, Siri, a route change) or failed.
    var onLost: (() -> Void)?

    private var engine: AVAudioEngine?
    private var observers: [NSObjectProtocol] = []

    var isRunning: Bool { engine != nil }

    func start() throws {
        #if DEBUG && targetEnvironment(simulator)
        if DemoMic.feed({ [weak self] b in self?.onBuffer?(b) }) { return }
        #endif
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default)
        try session.setActive(true)
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0,
              let converter = AVAudioConverter(from: inFormat, to: Self.format)
        else { throw ChunkedRecorder.RecorderError.couldNotStart }
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(inFormat.sampleRate / 10), format: inFormat) { [weak self] buf, _ in
            guard let out = Self.convert(buf, with: converter) else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.deliver(out) } }
        }
        engine.prepare()
        do { try engine.start() } catch { input.removeTap(onBus: 0); throw error }
        self.engine = engine
        let nc = NotificationCenter.default
        observers = [
            nc.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] note in
                guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
                MainActor.assumeIsolated { self?.lost() }
            },
            nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.lost() }
            },
        ]
    }

    func stop() {
        #if DEBUG && targetEnvironment(simulator)
        DemoMic.stop()
        #endif
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// RMS level of a buffer in dBFS (what AVAudioRecorder's averagePower reported).
    static func decibels(_ b: AVAudioPCMBuffer) -> Float {
        guard let p = b.floatChannelData?[0], b.frameLength > 0 else { return -160 }
        var sum: Float = 0
        for i in 0..<Int(b.frameLength) { sum += p[i] * p[i] }
        let rms = (sum / Float(b.frameLength)).squareRoot()
        return rms > 0 ? 20 * log10(rms) : -160
    }

    private func deliver(_ b: AVAudioPCMBuffer) {
        guard engine != nil else { return }   // buffers still in flight after stop()
        onBuffer?(b)
    }

    private func lost() {
        guard engine != nil else { return }
        onLost?()
    }

    /// Hardware format (often 48 kHz) → 16 kHz mono float. Runs on the audio thread.
    private nonisolated static func convert(_ buf: AVAudioPCMBuffer, with c: AVAudioConverter) -> AVAudioPCMBuffer? {
        let cap = AVAudioFrameCount(Double(buf.frameLength) * format.sampleRate / buf.format.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: cap) else { return nil }
        var fed = false
        var err: NSError?
        let status = c.convert(to: out, error: &err) { _, state in
            if fed { state.pointee = .noDataNow; return nil }
            fed = true
            state.pointee = .haveData
            return buf
        }
        return status == .error || out.frameLength == 0 ? nil : out
    }
}

/// One AAC (.m4a) file, 16 kHz mono 32 kbps, written from MicStream buffers. Each file is
/// complete and decodes on its own once closed.
@MainActor
final class AACFileWriter {
    let url: URL
    let index: Int
    private var file: AVAudioFile?
    private(set) var frames: AVAudioFramePosition = 0

    var seconds: TimeInterval { Double(frames) / MicStream.sampleRate }
    var ms: Int { Int(seconds * 1000) }

    init(prefix: String, index: Int = 0) throws {
        self.index = index
        url = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)-\(index).m4a")
        file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    func write(_ b: AVAudioPCMBuffer) throws {
        guard let file else { return }
        try file.write(from: b)
        frames += AVAudioFramePosition(b.frameLength)
    }

    /// Finishes the file (releasing AVAudioFile writes its header) and returns it.
    func close() -> AudioChunk {
        file = nil
        #if DEBUG
        if RecordingTest.mode != nil {
            let readable = (try? AVAudioFile(forReading: url)).map { Double($0.length) / $0.fileFormat.sampleRate } ?? -1
            RecordingTest.log(String(format: "closed file %d: wrote %.2f s, file holds %.2f s", index, seconds, readable))
        }
        #endif
        return AudioChunk(index: index, url: url, ms: ms)
    }

    func discard() {
        file = nil
        try? FileManager.default.removeItem(at: url)
    }
}
