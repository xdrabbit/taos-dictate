import AVFoundation
import UIKit
import WebKit

/// Records inside the keyboard. Keyboard extensions get no microphone of their own, but a
/// web view in one can call getUserMedia: WebKit's own process does the capturing, under the
/// app's microphone permission. Public API only, but Apple could close it, so the caller
/// falls back to recording in the app (KeyboardSession).
///
/// Adapted from github.com/stephancill/ios-keyboard-dictation:
///   MIT License
///
///   Copyright (c) 2026 Stephan Cilliers
///
///   Permission is hereby granted, free of charge, to any person obtaining a copy
///   of this software and associated documentation files (the "Software"), to deal
///   in the Software without restriction, including without limitation the rights
///   to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
///   copies of the Software, and to permit persons to whom the Software is
///   furnished to do so, subject to the following conditions:
///
///   The above copyright notice and this permission notice shall be included in all
///   copies or substantial portions of the Software.
///
///   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
///   IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
///   FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
///   AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
///   LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
///   OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
///   SOFTWARE.
@MainActor
final class WebMic: NSObject {
    enum Failure {
        /// This phone won't let the keyboard record (Lockdown Mode, or Apple closed it).
        case unavailable
        /// Couldn't start just now, e.g. during a call.
        case busy
    }

    var onStarted: (() -> Void)?
    /// Never started.
    var onFailed: ((Failure) -> Void)?
    /// Started, then cut off by a call or another app. What was heard is in the file.
    var onCut: (() -> Void)?

    private(set) var capturing = false
    private(set) var bytes = 0
    var seconds: Double { Double(bytes) / 32_000 }

    private var web: WKWebView?
    private var started = false
    private var lastAudio = Date()
    private var file: FileHandle?
    private var beat: Timer?
    private var giveUp: Timer?
    private var hadMusic = false

    /// The web view has to be in the keyboard's view for WebKit to capture.
    func start(in view: UIView) {
        capturing = true; started = false; bytes = 0
        hadMusic = AVAudioSession.sharedInstance().isOtherAudioPlaying
        Self.audioLog("start: music playing \(hadMusic)")
        giveUp = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.failed(.busy) }
        }
        let c = WKWebViewConfiguration()
        c.allowsInlineMediaPlayback = true
        c.mediaTypesRequiringUserActionForPlayback = []
        c.websiteDataStore = .nonPersistent()
        c.userContentController.add(WeakHandler(self), name: "cap")
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: c)
        w.uiDelegate = self
        w.navigationDelegate = self
        w.alpha = 0.01
        w.isUserInteractionEnabled = false
        w.accessibilityElementsHidden = true
        view.addSubview(w)
        view.sendSubviewToBack(w)
        web = w
        // An https base gives the page the secure context getUserMedia needs.
        w.loadHTMLString(Self.page, baseURL: URL(string: "https://taos-keyboard.invalid/"))
    }

    func stop() {
        beat?.invalidate(); beat = nil
        giveUp?.invalidate(); giveUp = nil
        capturing = false
        try? file?.close()
        file = nil
        closePage()
    }

    /// The page goes after every dictation: while it lives, WebKit can keep the audio.
    private func closePage() {
        guard let w = web else { return }
        web = nil
        w.uiDelegate = nil
        w.navigationDelegate = nil
        w.configuration.userContentController.removeScriptMessageHandler(forName: "cap")
        w.evaluateJavaScript("stopCapture(); 0")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { w.removeFromSuperview() }
        guard hadMusic else { return }
        hadMusic = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            if self?.capturing != true { Self.giveBackAudio() }
        }
    }

    /// WebKit lets go of the audio without telling other apps, so music stays off. Taking it
    /// for a moment and letting go with the notice is what tells them to carry on.
    private static func giveBackAudio() {
        DispatchQueue.global(qos: .userInitiated).async {
            let s = AVAudioSession.sharedInstance()
            audioLog("after stop: music playing \(s.isOtherAudioPlaying)")
            guard !s.isOtherAudioPlaying else { return }
            do {
                try s.setCategory(.playback, mode: .default)
                try s.setActive(true)
                try s.setActive(false, options: .notifyOthersOnDeactivation)
                audioLog("notice sent")
            } catch { audioLog("notice failed: \(error)") }
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
                audioLog("3 s later: music playing \(s.isOtherAudioPlaying)")
            }
        }
    }

    // TEMPORARY, remove before the PR: did the music come back?
    private static func audioLog(_ s: String) {
        let d = KeyboardBridge.defaults
        d?.set(((d?.stringArray(forKey: "kb.audio.log") ?? []) + ["\(Date().formatted(date: .omitted, time: .standard)) \(s)"]).suffix(40).map { $0 }, forKey: "kb.audio.log")
    }

    func tearDown() { stop() }

    private func begin() {
        guard capturing else { return }
        // The page lets go of the mic if the keyboard stops answering for 3 s.
        beat = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.web?.evaluateJavaScript("hb(); 0")
                // The mic can go quiet without saying so.
                if self.started, Date().timeIntervalSince(self.lastAudio) > 3 { self.cut() }
            }
        }
        let w = web
        w?.evaluateJavaScript("startCapture(); 0") { [weak self] _, e in
            MainActor.assumeIsolated { if e != nil, self?.web === w { self?.failed(.unavailable) } }
        }
    }

    private func failed(_ why: Failure) {
        guard capturing, !started else { return }
        stop()
        onFailed?(why)
    }

    private func cut() {
        guard capturing, started else { return }
        stop()
        onCut?()
    }

    private func openFile() -> Bool {
        guard let u = PendingDictation.pcmURL, FileManager.default.createFile(atPath: u.path, contents: nil),
              let h = try? FileHandle(forWritingTo: u) else { return false }
        file = h
        return true
    }

    fileprivate func handle(_ body: Any) {
        guard let d = body as? [String: Any], let type = d["type"] as? String else { return }
        switch type {
        case "ready":
            begin()
        case "started":
            guard capturing else { return }
            // Only now does this dictation replace an unfinished one.
            guard openFile() else { failed(.unavailable); return }
            giveUp?.invalidate(); giveUp = nil
            started = true
            lastAudio = Date()
            onStarted?()
        case "audio":
            guard capturing, let s = d["data"] as? String, let b = Data(base64Encoded: s) else { return }
            do { try file?.write(contentsOf: b) } catch { cut(); return }
            bytes += b.count
            lastAudio = Date()
        case "interrupted":
            if started { cut() } else { failed(.busy) }
        default:
            let name = d["reason"] as? String ?? ""
            let closed = ["NotAllowedError", "SecurityError", "TypeError"].contains { name.hasPrefix($0) }
            failed(closed ? .unavailable : .busy)
        }
    }

    /// The recording as the m4a the server's contract asks for.
    nonisolated static func writeM4A() throws -> URL {
        guard let src = PendingDictation.pcmURL else { throw CocoaError(.fileNoSuchFile) }
        let pcm = try Data(contentsOf: src)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
        let frames = AVAudioFrameCount(pcm.count / 2)
        guard frames > 0, let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        buf.frameLength = frames
        pcm.withUnsafeBytes { buf.int16ChannelData![0].update(from: $0.bindMemory(to: Int16.self).baseAddress!, count: Int(frames)) }
        var out: AVAudioFile? = try AVAudioFile(
            forWriting: url,
            settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16_000,
                       AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000],
            commonFormat: .pcmFormatInt16, interleaved: true)
        try out?.write(from: buf)
        if #available(iOS 18.0, *) { out?.close() }
        out = nil
        return url
    }

    private static let page = """
    <!doctype html><html><body><script>
    const post = m => window.webkit.messageHandlers.cap.postMessage(m);
    const enc = s => { const b = new Uint8Array(s.buffer, 0, s.length * 2); let t = '';
      for (let i = 0; i < b.length; i += 0x8000) t += String.fromCharCode.apply(null, b.subarray(i, i + 0x8000)); return btoa(t); };
    let last = performance.now(); window.hb = () => { last = performance.now(); };
    let stopC = () => {}; window.stopCapture = () => stopC();
    window.startCapture = async () => {
      let done = false, stream, ctx, src, proc, sink, dog;
      const as = navigator.audioSession, prev = as?.type ?? 'auto';
      const clean = () => { if (done) return; done = true; clearInterval(dog);
        // First: WebKit keeps the audio session, and music stays off, while a type is set.
        try { if (as) as.type = prev; } catch (_) {}
        if (proc) { proc.onaudioprocess = null; proc.disconnect(); } src?.disconnect(); sink?.disconnect();
        stream?.getTracks().forEach(t => t.stop()); ctx?.close().catch(() => {}); };
      const cut = r => { if (!done) { clean(); post({type: 'interrupted', reason: r}); } };
      stopC = clean;
      try {
        try { if (as) as.type = 'play-and-record'; } catch (_) {}
        stream = await navigator.mediaDevices.getUserMedia({audio: {echoCancellation: true, noiseSuppression: true, autoGainControl: true}});
        if (done) { stream.getTracks().forEach(t => t.stop()); return; }
        stream.getAudioTracks()[0].onended = () => cut('track-ended');
        ctx = new AudioContext({latencyHint: 'interactive'}); await ctx.resume();
        proc = ctx.createScriptProcessor(1024, 1, 1); sink = ctx.createGain(); sink.gain.value = 0;
        proc.connect(sink); sink.connect(ctx.destination);
        src = ctx.createMediaStreamSource(stream); src.connect(proc);
        ctx.onstatechange = () => { if (ctx.state !== 'running') cut('context-' + ctx.state); };
        last = performance.now();
        dog = setInterval(() => { if (performance.now() - last > 3000) cut('keyboard-went-quiet'); }, 500);
        const step = ctx.sampleRate / 16000; let pos = 0, sum = 0, n = 0;
        proc.onaudioprocess = e => { const x = e.inputBuffer.getChannelData(0);
          const out = new Int16Array(Math.ceil(x.length / step) + 1); let w = 0;
          for (const v of x) { sum += v; n++; pos++; if (pos >= step) { pos -= step; out[w++] = Math.max(-1, Math.min(1, sum / n)) * 32767; sum = 0; n = 0; } }
          if (w) post({type: 'audio', data: enc(out.subarray(0, w))}); };
        post({type: 'started'});
      } catch (e) { if (done) return; clean(); post({type: 'failed', reason: e.name + ': ' + e.message}); }
    };
    post({type: 'ready'});
    </script></body></html>
    """
}

extension WebMic: WKUIDelegate, WKNavigationDelegate {
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(type == .microphone ? .grant : .deny)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if started { cut() } else { failed(.busy) }
        tearDown()
    }
}

/// The web view would otherwise keep WebMic alive.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WebMic?
    init(_ target: WebMic) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        MainActor.assumeIsolated { target?.handle(m.body) }
    }
}
