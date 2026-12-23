import AppKit
import AVFoundation
import ApplicationServices

/// Two ways to talk with Right Option, no setting needed:
///  - hold it, talk, let go → typed where the cursor is;
///  - tap it (let go within a moment) → keeps listening hands-free; tap again → typed.
/// While listening, Shift flips the output between the spoken language and the
/// other language, and TAOS remembers that choice for the app you're typing in
/// (Messages in Spanish, the terminal unchanged). Escape stops without typing.
@MainActor
final class HoldToTalk: ObservableObject {
    enum Phase: Equatable { case idle, listening, working }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var message: String?
    /// The default output (nil = same language as spoken), for apps with no
    /// choice of their own. The menu's Output picker.
    @Published var target: String? = SharedPrefs.target {
        didSet { SharedPrefs.target = target }
    }
    /// How many apps have their own output language (the menu's reset line).
    @Published private(set) var perAppCount = AppLanguages.count
    /// This dictation's app and output.
    private var app: (id: String, name: String)?
    private var activeTarget: String?
    /// Shift pressed during this take: the language was chosen by hand.
    private var swappedThisTake = false
    @Published private(set) var trusted = AXIsProcessTrusted()
    /// The last few dictations (the menu's Recent), so none is ever lost.
    @Published private(set) var recent = MacRecent.load()
    /// The last dictation, for "Redo last in …" (wrong language: take it back, type it in the other).
    @Published private(set) var last: Last?
    struct Last {
        let raw: String, source: String, target: String?, style: DictateStyle
        let app: (id: String, name: String)?
        let typedAt: Date?
        /// The output language "Redo" would switch to.
        var flipped: String? { target == nil ? SharedPrefs.otherLanguage : nil }
        var flippedLabel: String { Language.named(flipped ?? source).label }
    }

    /// One request is one chunk on the server: stop and send at 4:30.
    private static let maxSeconds: TimeInterval = 270
    /// Shorter than this is a stray take, not a dictation.
    private static let minMs = 350
    /// Let go of the key sooner than this and it was a tap: keep listening.
    private static let tapSeconds: TimeInterval = 0.35

    private let auth: AuthManager
    private let recorder = MacRecorder()
    private var hotkey: HotkeyMonitor?
    private var held = false
    /// Key event times (NSEvent.timestamp, seconds since boot).
    private var downAt: TimeInterval = 0
    private var upAt: TimeInterval = 0
    /// Started by a tap: the next press of the key finishes.
    private var tapped = false
    private var capTimer: Timer?
    private var trustTimer: Timer?

    init(auth: AuthManager) {
        self.auth = auth
        installHotkey()
        if !trusted { watchTrust() }
    }

    var menuSymbol: String {
        switch phase {
        case .idle: return "mic"
        case .listening: return "mic.fill"
        case .working: return "ellipsis.circle"
        }
    }

    var statusLine: String {
        switch phase {
        case .idle: return L("mac.hold_hint")
        case .listening: return L(tapped ? "mac.listening_tapped" : "mac.listening")
        case .working: return L("speak.working")
        }
    }

    /// The menu's "Stop and type" while listening (when the key tap didn't take).
    func stopFromMenu() { guard phase == .listening else { return }; finish() }

    /// The menu's "Cancel" while listening: stop without typing.
    func cancelFromMenu() { escape() }

    /// "Redo last in …": the same words in the other output language. If the
    /// last one was typed into the app still in front a few minutes ago, ⌘Z takes
    /// it back first and the new one is typed in its place; otherwise it's copied.
    /// That app keeps the new choice, so the next one comes out right.
    func redoLast() {
        guard let l = last, phase == .idle else { return }
        let target = l.flipped
        if let a = l.app { AppLanguages.set(target, for: a.id); perAppCount = AppLanguages.count }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let replace = l.typedAt.map { Date().timeIntervalSince($0) < 300 } == true && front == l.app?.id
        phase = .working
        HUD.shared.show(.working)
        Task {
            var notTyped = false
            defer { phase = .idle; if notTyped { HUD.shared.flash(.notTyped) } else { HUD.shared.hide() } }
            do {
                let r = try await DictateAPI(tokens: auth.tokenProvider)
                    .restyle(raw: l.raw, style: l.style, source: l.source, target: target)
                recent = MacRecent.add(r.styled)
                var typed = false
                if replace {
                    Inserter.undo()
                    try? await Task.sleep(for: .milliseconds(250))
                    typed = await Inserter.insert(r.styled) == .typed
                    if !typed { notTyped = true; message = L("mac.recent_copied") }
                } else {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(r.styled, forType: .string)
                    notTyped = true
                    message = L("mac.recent_copied")
                }
                last = Last(raw: l.raw, source: l.source, target: target, style: l.style, app: l.app,
                            typedAt: typed ? Date() : nil)
            } catch DictateError.signedOut {
                message = L("error.signed_out")
                auth.sessionRejected()
            } catch {
                message = error.localizedDescription
            }
        }
    }

    var isListening: Bool { phase == .listening }

    /// Puts one of the recent dictations back on the clipboard.
    func copyRecent(_ item: MacRecent.Item) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.text, forType: .string)
        message = L("mac.recent_copied")
    }

    func clearRecent() { MacRecent.clear(); recent = [] }

    // MARK: Permissions

    /// Accessibility lets TAOS see the key from any app and paste for you.
    func askForTrust() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        watchTrust()
    }

    private func watchTrust() {
        trustTimer?.invalidate()
        trustTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, AXIsProcessTrusted() else { return }
                self.trusted = true
                self.trustTimer?.invalidate()
                self.installHotkey() // global monitors start delivering once trusted
            }
        }
    }

    private func installHotkey() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-sandboxSelfTest") {
            hotkey = HotkeyMonitor(onDown: { _ in HoldToTalk.sbx(" talk key down") },
                                   onUp: { _ in HoldToTalk.sbx(" talk key up") },
                                   onCancel: {}, onShift: {}, onEscape: {})
            Self.sandboxSelfTest()
            return
        }
        #endif
        hotkey = HotkeyMonitor(
            onDown: { [weak self] t in self?.keyDown(at: t) },
            onUp: { [weak self] t in self?.keyUp(at: t) },
            onCancel: { [weak self] in self?.cancel() },
            onShift: { [weak self] in self?.swapOutput() },
            onEscape: { [weak self] in self?.escape() }
        )
    }

    // MARK: Hold or tap to talk

    private func keyDown(at t: TimeInterval) {
        held = true
        downAt = t
        if phase == .listening, tapped { finish(); return } // the second tap
        guard phase == .idle else { return }
        guard case .signedIn = auth.state else {
            message = L("mac.sign_in_first")
            return
        }
        message = nil
        tapped = false
        let front = NSWorkspace.shared.frontmostApplication
        app = front?.bundleIdentifier.map { ($0, front?.localizedName ?? $0) }
        activeTarget = app.flatMap { AppLanguages.choice(for: $0.id) } ?? target
        swappedThisTake = false
        Task {
            guard await MacRecorder.permission() else {
                message = L("error.mic_denied")
                return
            }
            guard phase == .idle else { return }
            // Let go before the mic was ready: a quick tap still starts hands-free;
            // a longer hold that already ended (e.g. the permission prompt) does not.
            if !held {
                guard upAt - downAt < Self.tapSeconds + 0.5 else { return }
                tapped = true
            }
            do {
                try recorder.start()
            } catch {
                message = L("error.mic_failed")
                return
            }
            phase = .listening
            Feedback.start()
            refreshHUD()
            capTimer = Timer.scheduledTimer(withTimeInterval: Self.maxSeconds, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.finish() }
            }
        }
    }

    private func keyUp(at t: TimeInterval) {
        held = false
        upAt = t
        guard phase == .listening, !tapped else { return }
        // Measured between the key events themselves: starting the mic can hold up
        // the main thread, and a tap must not turn into a too-short hold.
        if upAt - downAt < Self.tapSeconds {
            tapped = true // a tap: keep listening until the next one
            refreshHUD()
        } else {
            finish()
        }
    }

    /// Another key pressed while holding (e.g. ⌥E for an accent): not a dictation.
    /// Hands-free listening ignores other keys; Escape stops it.
    private func cancel() {
        guard phase == .listening, !tapped else { return }
        stopListening()
    }

    private func escape() {
        guard phase == .listening else { return }
        stopListening()
    }

    private func stopListening() {
        capTimer?.invalidate()
        recorder.cancel()
        phase = .idle
        tapped = false
        HUD.shared.hide()
    }

    /// Shift while listening: same language ⇄ the other language, remembered
    /// for this app.
    private func swapOutput() {
        guard phase == .listening else { return }
        followFrontApp()
        activeTarget = activeTarget == nil ? SharedPrefs.otherLanguage : nil
        swappedThisTake = true
        if let app { AppLanguages.set(activeTarget, for: app.id); perAppCount = AppLanguages.count }
        NSSound(named: "Morse")?.play()
        refreshHUD()
    }

    /// Back to the default output everywhere.
    func forgetPerAppLanguages() {
        AppLanguages.clear()
        perAppCount = 0
    }

    private var outputLabel: String {
        let lang = activeTarget.map { Language.named($0).label } ?? L("speak.same")
        return app.map { "\(lang) · \($0.name)" } ?? lang
    }

    private func refreshHUD() {
        guard phase == .listening else { return }
        HUD.shared.show(.listening(output: outputLabel, tapped: tapped))
    }

    private func finish() {
        capTimer?.invalidate()
        guard phase == .listening, let take = recorder.stop() else { return }
        tapped = false
        Feedback.stop()
        guard take.ms >= Self.minMs else {
            try? FileManager.default.removeItem(at: take.url)
            phase = .idle
            HUD.shared.hide()
            return
        }
        if !swappedThisTake { followFrontApp() }
        phase = .working
        HUD.shared.show(.working)
        let api = DictateAPI(tokens: auth.tokenProvider)
        Task {
            var notTyped = false
            defer {
                try? FileManager.default.removeItem(at: take.url)
                phase = .idle
                if notTyped { HUD.shared.flash(.notTyped) } else { HUD.shared.hide() }
            }
            do {
                let source = SharedPrefs.myLanguage
                let style = DictateStyle(rawValue: SharedPrefs.style) ?? .professional
                let result = try await api.speak(audio: take.url, source: source, style: style, target: activeTarget)
                let outcome = await Inserter.insert(result.styled)
                // Said into a password box: typed, and kept nowhere (not in Recent, not for Redo).
                guard outcome != .typedSecret else { last = nil; return }
                recent = MacRecent.add(result.styled)
                switch outcome {
                case .typed, .typedSecret: break
                case .noTextBox: notTyped = true; message = L("mac.recent_copied")
                case .needsPermission: message = L("mac.copied_instead")
                }
                last = Last(raw: result.raw, source: source, target: activeTarget, style: style, app: app,
                            typedAt: outcome == .typed ? Date() : nil)
            } catch DictateError.signedOut {
                message = L("error.signed_out")
                auth.sessionRejected()
            } catch {
                message = error.localizedDescription
            }
        }
    }

    #if DEBUG
    /// Can the sandboxed app still do its three jobs? Logs with [taos-sbx].
    /// The talk key is checked by pressing Right Option (or a synthetic flagsChanged).
    nonisolated static func sbx(_ m: String) {
        print("[taos-sbx] " + m); fflush(stdout)
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("taos-sbx.log")
        let line = Data("\(Date()) \(m)\n".utf8)
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line); try? h.close() }
        else { try? line.write(to: url) }
    }

    static func sandboxSelfTest() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-"
            Self.sbx(" trusted=\(AXIsProcessTrusted()) post=\(CGPreflightPostEventAccess()) listen=\(CGPreflightListenEventAccess()) front=\(front) focus=\(Inserter.focusedField())")
            Self.sbx(" insert=\(Inserter.insert("[paste test] "))")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                Self.sbx(" axInsert=\(Inserter.axInsertForTest("[AX test] "))")
            }
        }
    }
    #endif

    /// The words land in the app in front when listening stops, so that app's
    /// language counts, not the one in front when the key went down
    /// (start in Messages, click into Claude, stop: English, not Messages' Spanish).
    private func followFrontApp() {
        let front = NSWorkspace.shared.frontmostApplication
        guard let id = front?.bundleIdentifier, id != app?.id,
              id != Bundle.main.bundleIdentifier else { return }
        app = (id, front?.localizedName ?? id)
        activeTarget = AppLanguages.choice(for: id) ?? target
    }
}

/// The recording: AAC, 16 kHz mono, like the phone.
final class MacRecorder {
    private var recorder: AVAudioRecorder?
    private var started: Date?

    static func permission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    func start() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("taos-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 24_000
        ]
        let r = try AVAudioRecorder(url: url, settings: settings)
        guard r.record() else { throw CocoaError(.fileWriteUnknown) }
        recorder = r
        started = Date()
    }

    func stop() -> (url: URL, ms: Int)? {
        guard let r = recorder, let s = started else { return nil }
        r.stop()
        recorder = nil
        started = nil
        return (r.url, Int(Date().timeIntervalSince(s) * 1000))
    }

    func cancel() {
        if let take = stop() { try? FileManager.default.removeItem(at: take.url) }
    }
}

/// Short system sounds so you know it heard the key without looking.
enum Feedback {
    static func start() { NSSound(named: "Tink")?.play() }
    static func stop() { NSSound(named: "Pop")?.play() }
}

/// The output language each app gets, remembered from Shift (kept on this Mac).
/// Stored per bundle ID: "" = same language as spoken, a code = translate.
/// An app with no entry uses the menu's default.
enum AppLanguages {
    private static let key = "taos.mac.outputByApp"
    private static var all: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// nil = no choice for this app (use the default); .some(nil) = Same.
    static func choice(for app: String) -> String?? {
        guard let v = all[app] else { return nil }
        return .some(v.isEmpty ? nil : v)
    }

    static func set(_ target: String?, for app: String) { all[app] = target ?? "" }
    static func clear() { all = [:] }
    static var count: Int { all.count }
}
