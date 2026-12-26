#if DEBUG && targetEnvironment(simulator)
import AVFoundation

/// Simulator only, for the tutorial videos (scripts/howto-video): plays demo.pcm from the App
/// Group (16 kHz mono Int16) into the recorders in real time instead of the Mac's microphone.
/// Everything after the microphone is the real app and the real server. No file, no effect.
@MainActor
enum DemoMic {
    private static var timer: Timer?

    static func feedPCM(_ deliver: @escaping @MainActor (Data) -> Void) -> Bool {
        guard let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: TaosConfig.appGroup),
              let pcm = try? Data(contentsOf: dir.appendingPathComponent("demo.pcm")) else { return false }
        // When the voice starts, so the video can play the same audio in step with the screen.
        try? String(Date().timeIntervalSince1970).write(to: dir.appendingPathComponent("demo.started"),
                                                        atomically: true, encoding: .utf8)
        let begun = Date()
        var sent = 0
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            MainActor.assumeIsolated {
                let due = Int(Date().timeIntervalSince(begun) * 16_000) * 2
                guard due > sent else { return }
                var d = sent < pcm.count ? pcm.subdata(in: sent..<min(due, pcm.count)) : Data()
                d.append(Data(count: due - sent - d.count))   // then a quiet room
                sent = due
                deliver(d)
            }
        }
        return true
    }

    static func feed(_ deliver: @escaping @MainActor (AVAudioPCMBuffer) -> Void) -> Bool {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
        return feedPCM { d in
            let n = d.count / 2
            guard n > 0, let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)) else { return }
            b.frameLength = AVAudioFrameCount(n)
            d.withUnsafeBytes { raw in
                for (i, v) in raw.bindMemory(to: Int16.self).enumerated() { b.floatChannelData![0][i] = Float(v) / 32_768 }
            }
            deliver(b)
        }
    }

    static func stop() { timer?.invalidate(); timer = nil }
}
#endif
