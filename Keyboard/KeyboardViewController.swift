import UIKit

/// TAOS keyboard: tap the mic, talk, tap again — the text is typed into the field.
///
/// iOS keyboards can't use the microphone, so the TAOS app records for us. The first
/// tap of a session opens the app (it starts listening at once); the user taps ◀ in the
/// status bar to come back and keeps talking. While the session is open, later taps
/// start and stop the app's recording directly. See KeyboardBridge.
final class KeyboardViewController: UIInputViewController {
    private let status = UILabel()
    private let mic = UIButton(type: .custom)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let stylePill = UIButton(type: .system)
    private let translatePill = UIButton(type: .system)
    private var globeButton: UIButton?
    private var letterGlobeButton: UIButton?
    private var deleteTimer: Timer?
    private var poll: Timer?
    /// We asked the app to stop and are waiting for text.
    private var waiting = false
    /// When the session was first seen gone while we were waiting (a call, iOS closed TAOS).
    private var lostSince: Date?
    /// The message in the Decode panel, and its 🔊.
    private var panelMessage: DecodedMessage?
    private let readButton = UIButton(type: .system)
    /// Decoder: request in flight (kept in the App Group so a fresh keyboard still
    /// shows it after the user comes back from the app), and the panel for the answer.
    private var decodeID: String? {
        get { KeyboardBridge.awaitingDecode }
        set { KeyboardBridge.awaitingDecode = newValue }
    }
    private let panel = UIStackView()
    private let panelText = UITextView()
    private var heightConstraint: NSLayoutConstraint?
    private var micRowView: UIView?
    /// The typing keys; they take the place of the mic, emoji and bottom rows.
    private var letters: LetterKeys?
    private var micViews: [UIView] = []
    private var typing = false

    private static let accent = UIColor(red: 0.86, green: 0.38, blue: 0.20, alpha: 1)
    private static let styles = ["formal", "professional", "conversational", "casual", "romantic", "verbatim"]
    private static let baseHeight: CGFloat = 276
    /// Their own recent emojis. (The fixed phrases went: they didn't earn a permanent row.)
    private static var quickReplies: [String] { RecentEmojis.list }
    private let quickStack = UIStackView()

    override func viewDidLoad() {
        super.viewDidLoad()
        buildUI()
        DarwinNotify.observe(KeyboardBridge.Note.state) { [weak self] in self?.refresh() }
    }

    #if DEBUG
    /// The app's -kbPreview screen hosts this keyboard in the Simulator to check layout.
    static var previewDecoded: DecodedMessage?
    private var previewShown = false
    #endif

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        #if DEBUG
        if let m = Self.previewDecoded, !previewShown {
            previewShown = true
            showPanel(m)
            return
        }
        #endif
        // Emojis they typed on Apple's emoji keyboard since we were last up.
        RecentEmojis.learn(from: textDocumentProxy.documentContextBeforeInput ?? "")
        fillQuickRow()
        // Without Full Access the mic can't work, so open on the typing keys.
        if !hasFullAccess { setTyping(true) }
        refresh()
        // Belt and braces: Darwin notifications can be missed while we're off screen.
        poll = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.refresh() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        poll?.invalidate(); poll = nil
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        globeButton?.isHidden = !needsInputModeSwitchKey
        letterGlobeButton?.isHidden = !needsInputModeSwitchKey
    }

    // MARK: UI

    private func buildUI() {
        guard let root = inputView else { return }

        status.font = .preferredFont(forTextStyle: .footnote)
        status.textColor = .secondaryLabel
        status.textAlignment = .center
        status.numberOfLines = 2
        status.adjustsFontSizeToFitWidth = true

        mic.layer.cornerRadius = 40
        mic.backgroundColor = Self.accent
        mic.tintColor = .white
        mic.setImage(UIImage(systemName: "mic.fill",
                             withConfiguration: UIImage.SymbolConfiguration(pointSize: 32, weight: .bold)), for: .normal)
        mic.addTarget(self, action: #selector(micTapped), for: .touchUpInside)
        mic.accessibilityLabel = L("speak.start")
        mic.translatesAutoresizingMaskIntoConstraints = false
        spinner.color = .white
        spinner.translatesAutoresizingMaskIntoConstraints = false
        mic.addSubview(spinner)

        for pill in [stylePill, translatePill] {
            var c = UIButton.Configuration.gray()
            c.cornerStyle = .capsule
            c.baseForegroundColor = .label
            c.titleLineBreakMode = .byTruncatingTail
            pill.configuration = c
        }
        stylePill.addTarget(self, action: #selector(cycleStyle), for: .touchUpInside)
        translatePill.addTarget(self, action: #selector(toggleTranslate), for: .touchUpInside)

        let micRow = UIStackView(arrangedSubviews: [stylePill, mic, translatePill])
        micRow.alignment = .center
        micRow.distribution = .equalCentering
        micRow.spacing = 12

        let globe = key(nil, symbol: "globe", action: nil)
        globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        globeButton = globe
        let decode = key(L("kb.decode"), symbol: "text.magnifyingglass", action: #selector(decodeTapped))
        decode.accessibilityHint = L("kb.decode_hint")
        let abc = key("ABC", symbol: nil, action: #selector(showLetters))
        let space = key(L("keyboard.space"), symbol: nil, action: #selector(spaceTapped))
        let delete = key(nil, symbol: "delete.left", action: nil)
        delete.addTarget(self, action: #selector(deleteDown), for: .touchDown)
        delete.addTarget(self, action: #selector(deleteUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        let ret = key(nil, symbol: "return", action: #selector(returnTapped))

        let quick = quickRow()

        let bottomRow = UIStackView(arrangedSubviews: [globe, abc, decode, space, delete, ret])
        bottomRow.spacing = 6
        space.widthAnchor.constraint(greaterThanOrEqualTo: bottomRow.widthAnchor, multiplier: 0.20).isActive = true

        panelText.isEditable = false
        panelText.font = .preferredFont(forTextStyle: .body)
        panelText.backgroundColor = .secondarySystemBackground
        panelText.layer.cornerRadius = 10
        panelText.textContainerInset = UIEdgeInsets(top: 8, left: 6, bottom: 8, right: 6)
        // iOS 26 softly blurs a scroll view's edges; in a box this short that blurs the text itself.
        if #available(iOS 26.0, *) {
            for edge in [panelText.topEdgeEffect, panelText.bottomEdgeEffect,
                         panelText.leftEdgeEffect, panelText.rightEdgeEffect] { edge.isHidden = true }
        }
        let close = key(nil, symbol: "xmark", action: #selector(closePanel))
        close.accessibilityLabel = L("kb.close")
        let reply = key(L("kb.reply"), symbol: "mic.fill", action: #selector(replyTapped))
        reply.configuration?.baseBackgroundColor = Self.accent
        reply.configuration?.baseForegroundColor = .white
        readButton.configuration = key(nil, symbol: "speaker.wave.2.fill", action: nil).configuration
        readButton.addTarget(self, action: #selector(readTapped), for: .touchUpInside)
        readButton.accessibilityLabel = L("read.aloud")
        readButton.widthAnchor.constraint(equalToConstant: 52).isActive = true
        let panelButtons = UIStackView(arrangedSubviews: [close, readButton, reply])
        panelButtons.spacing = 8
        close.widthAnchor.constraint(equalToConstant: 52).isActive = true
        panel.axis = .vertical
        panel.spacing = 6
        panel.addArrangedSubview(panelText)
        panel.addArrangedSubview(panelButtons)
        panel.isHidden = true
        panelButtons.heightAnchor.constraint(equalToConstant: 40).isActive = true
        // The panel takes the place of the status line and mic row, so the keyboard
        // never changes height (iOS doesn't reliably resize a keyboard on screen).
        // The text view is the one flexible piece: it gets whatever room is left.
        panelText.setContentHuggingPriority(.defaultLow, for: .vertical)
        panelText.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        for v in [status, micRow, quick, bottomRow, panelButtons] as [UIView] {
            v.setContentHuggingPriority(.required, for: .vertical)
            v.setContentCompressionResistancePriority(.required, for: .vertical)
        }
        micRowView = micRow
        micViews = [micRow, quick, bottomRow]

        let letterGlobe = key(nil, symbol: "globe", action: nil)
        letterGlobe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        letterGlobeButton = letterGlobe
        let keys = LetterKeys(globe: letterGlobe)
        keys.isHidden = true
        keys.onType = { [weak self] text, replacing in
            guard let self else { return }
            if replacing { self.textDocumentProxy.deleteBackward() }
            self.textDocumentProxy.insertText(text)
        }
        keys.onDeleteDown = { [weak self] in self?.deleteDown() }
        keys.onDeleteUp = { [weak self] in self?.deleteUp() }
        keys.onMic = { [weak self] in self?.setTyping(false) }
        letters = keys

        let stack = UIStackView(arrangedSubviews: [panel, status, keys, micRow, quick, bottomRow])
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),
            mic.widthAnchor.constraint(equalToConstant: 80),
            mic.heightAnchor.constraint(equalToConstant: 80),
            spinner.centerXAnchor.constraint(equalTo: mic.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: mic.centerYAnchor),
            stylePill.widthAnchor.constraint(equalTo: translatePill.widthAnchor),
            stylePill.widthAnchor.constraint(lessThanOrEqualTo: micRow.widthAnchor, multiplier: 0.33),
            bottomRow.heightAnchor.constraint(equalToConstant: 44),
        ])
        // Apple's way to change a keyboard's height: a constraint on the view itself.
        let h = view.heightAnchor.constraint(equalToConstant: Self.baseHeight)
        h.priority = UILayoutPriority(999)
        h.isActive = true
        heightConstraint = h
    }

    /// A sideways-scrolling row of quick replies.
    private func quickRow() -> UIView {
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        let row = quickStack
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        fillQuickRow()
        scroll.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            row.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            row.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 34),
        ])
        return scroll
    }

    /// (Re)builds the quick row. Only when the keyboard comes up, so nothing moves under a finger.
    private func fillQuickRow() {
        quickStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for text in Self.quickReplies {
            let emoji = text.count == 1 && text.first!.isEmoji
            var c = UIButton.Configuration.gray()
            c.title = text
            c.cornerStyle = .capsule
            c.baseForegroundColor = .label
            c.contentInsets = emoji
                ? NSDirectionalEdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8)
                : NSDirectionalEdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14)
            c.buttonSize = .small
            let b = UIButton(configuration: c, primaryAction: UIAction { [weak self] _ in self?.insert(text) })
            b.accessibilityLabel = text
            b.setContentHuggingPriority(.required, for: .horizontal)
            b.setContentCompressionResistancePriority(.required, for: .horizontal)
            quickStack.addArrangedSubview(b)
        }
    }

    private func key(_ title: String?, symbol: String?, action: Selector?) -> UIButton {
        var c = UIButton.Configuration.gray()
        c.title = title
        c.image = symbol.flatMap { UIImage(systemName: $0) }
        c.baseForegroundColor = .label
        c.cornerStyle = .medium
        let b = UIButton(configuration: c)
        if let action { b.addTarget(self, action: action, for: .touchUpInside) }
        return b
    }

    // MARK: Typing

    @objc private func showLetters() {
        if !panel.isHidden { closePanel() }
        setTyping(true)
    }

    private func setTyping(_ on: Bool) {
        typing = on
        letters?.isHidden = !on
        micViews.forEach { $0.isHidden = on }
        updateShift()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        updateShift()
    }

    private func updateShift() {
        guard typing else { return }
        let wanted = textDocumentProxy.autocapitalizationType ?? .sentences
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        let start = before.isEmpty || before.hasSuffix("\n")
            || before.range(of: "[.!?…]\\s+$", options: .regularExpression) != nil
        letters?.updateShift(sentenceStart: wanted != .none && start)
    }

    // MARK: State

    private func refresh() {
        updatePills()
        readButton.configuration?.image = UIImage(systemName: KeyboardBridge.readPlaying ? "stop.fill" : "speaker.wave.2.fill")

        guard hasFullAccess else {
            setMic(.idle, enabled: false)
            status.text = L("keyboard.need_full_access")
            return
        }

        if let text = KeyboardBridge.takeResult() {
            insert(text)
            waiting = false
        }
        if let id = decodeID, let m = KeyboardBridge.decodeResult(for: id) {
            decodeID = nil
            showPanel(m)
        }

        let alive = KeyboardBridge.sessionAlive
        // Waiting on a session that has gone: give it a few seconds, then say so instead
        // of spinning forever.
        if waiting && !alive {
            if lostSince == nil { lostSince = Date() }
            if let t = lostSince, Date().timeIntervalSince(t) > 6 {
                waiting = false
                lostSince = nil
                setMic(.idle)
                status.text = L("kb.lost")
                return
            }
        } else {
            lostSince = nil
        }
        let phase: KeyboardBridge.Phase = alive ? KeyboardBridge.phase : (waiting ? .working : .idle)
        switch phase {
        case .listening:
            setMic(.listening)
            let secs = Int(Date().timeIntervalSince(KeyboardBridge.listenStart ?? Date()))
            status.text = String(format: L("kb.listening"), secs / 60, secs % 60)
        case .working:
            setMic(.working)
            status.text = L(decodeID != nil ? "session.decoding" : "speak.working")
        case .error:
            setMic(.idle)
            waiting = false
            decodeID = nil
            status.text = KeyboardBridge.error ?? L("kb.tap_to_talk")
        case .idle:
            setMic(.idle)
            status.text = decodeID != nil ? L("session.decoding")
                : L(alive ? "kb.tap_to_talk" : "kb.tap_to_start")
        }
    }

    private enum MicLook { case idle, listening, working }
    private func setMic(_ look: MicLook, enabled: Bool = true) {
        mic.isEnabled = enabled && look != .working
        mic.alpha = enabled ? 1 : 0.4
        mic.backgroundColor = look == .listening ? .systemRed : Self.accent
        mic.imageView?.alpha = look == .working ? 0 : 1
        let icon = look == .listening ? "stop.fill" : "mic.fill"
        mic.setImage(UIImage(systemName: icon,
                             withConfiguration: UIImage.SymbolConfiguration(pointSize: 32, weight: .bold)), for: .normal)
        mic.accessibilityLabel = L(look == .listening ? "speak.stop" : "speak.start")
        if look == .working { spinner.startAnimating() } else { spinner.stopAnimating() }
    }

    private func updatePills() {
        let style = SharedPrefs.style
        stylePill.configuration?.title = L("style.\(style)")
        let mine = SharedPrefs.myLanguage.uppercased(), other = SharedPrefs.otherLanguage.uppercased()
        let on = SharedPrefs.target != nil
        translatePill.configuration?.title = on ? "\(mine) → \(other)" : mine
        translatePill.configuration?.baseBackgroundColor = on ? Self.accent : nil
        translatePill.configuration?.baseForegroundColor = on ? .white : .label
        translatePill.accessibilityLabel = String(format: L(on ? "kb.translate_on" : "kb.translate_off"), other)
    }

    // MARK: Actions

    @objc private func micTapped() {
        guard hasFullAccess else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if KeyboardBridge.sessionAlive && KeyboardBridge.phase == .listening {
            waiting = true
            DarwinNotify.post(KeyboardBridge.Note.stop)
            setMic(.working)
            status.text = L("speak.working")
            return
        }
        KeyboardBridge.requestID = UUID().uuidString
        if KeyboardBridge.sessionAlive {
            DarwinNotify.post(KeyboardBridge.Note.start)
            setMic(.listening)
            status.text = String(format: L("kb.listening"), 0, 0)
        } else {
            openApp()
        }
    }

    @objc private func cycleStyle() {
        let i = Self.styles.firstIndex(of: SharedPrefs.style) ?? 1
        SharedPrefs.style = Self.styles[(i + 1) % Self.styles.count]
        updatePills()
    }

    @objc private func toggleTranslate() {
        SharedPrefs.target = SharedPrefs.target == nil ? SharedPrefs.otherLanguage : nil
        updatePills()
    }

    /// Types the text, adding a space if it would otherwise run into the previous word.
    private func insert(_ text: String) {
        var t = text
        if let before = textDocumentProxy.documentContextBeforeInput, let lastChar = before.last,
           !lastChar.isWhitespace, !(t.first?.isWhitespace ?? true) {
            t = " " + t
        }
        textDocumentProxy.insertText(t)
        RecentEmojis.learn(from: text)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    // MARK: Decoder

    /// Decode what the user copied (long-press a message → Copy).
    @objc private func decodeTapped() {
        guard hasFullAccess else { return }
        guard let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            status.text = L("kb.copy_first")
            return
        }
        decodeID = KeyboardBridge.requestDecode(text)
        status.text = L("session.decoding")
        if KeyboardBridge.sessionAlive {
            DarwinNotify.post(KeyboardBridge.Note.decode)
        } else {
            openApp(decode: true)
        }
    }

    private func showPanel(_ m: DecodedMessage) {
        setTyping(false)
        panelMessage = m
        let body = NSMutableAttributedString()
        let bold = UIFont.preferredFont(forTextStyle: .body).withTraits(.traitBold)
        if let s = m.summary, !s.isEmpty {
            body.append(NSAttributedString(string: s + "\n", attributes: [.font: bold, .foregroundColor: UIColor.label]))
        }
        if let asks = m.asks, !asks.isEmpty {
            body.append(NSAttributedString(string: asks.map { "→ " + $0 }.joined(separator: "\n") + "\n", attributes: [
                .font: bold, .foregroundColor: Self.accent]))
        }
        if body.length > 0 {
            body.append(NSAttributedString(string: "\n" + L("decoder.translation") + "\n", attributes: [
                .font: UIFont.preferredFont(forTextStyle: .footnote), .foregroundColor: UIColor.secondaryLabel]))
        }
        body.append(NSAttributedString(string: m.translation, attributes: [
            .font: UIFont.preferredFont(forTextStyle: .body), .foregroundColor: UIColor.label]))
        if !m.notes.isEmpty {
            body.append(NSAttributedString(string: "\n\n" + L("decoder.notes") + "\n" +
                                           m.notes.map { "• " + $0 }.joined(separator: "\n"), attributes: [
                .font: UIFont.preferredFont(forTextStyle: .footnote), .foregroundColor: UIColor.secondaryLabel]))
        }
        panelText.attributedText = body
        panelText.setContentOffset(.zero, animated: false)
        status.isHidden = true
        micRowView?.isHidden = true
        panel.isHidden = false
        view.setNeedsLayout()
    }

    /// Ask TAOS (which holds the audio) to read the panel aloud: the short version
    /// when there is one, else the translation. Tap again to stop.
    @objc private func readTapped() {
        guard let m = panelMessage else { return }
        guard KeyboardBridge.sessionAlive else { status.text = L("kb.tap_to_start"); return }
        if !KeyboardBridge.readPlaying {
            let short = [m.summary ?? ""] + (m.asks ?? [])
            let text = (m.summary?.isEmpty == false) ? short.filter { !$0.isEmpty }.joined(separator: "\n") : m.translation
            KeyboardBridge.readText = text
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        DarwinNotify.post(KeyboardBridge.Note.read)
    }

    @objc private func closePanel() {
        if KeyboardBridge.readPlaying { DarwinNotify.post(KeyboardBridge.Note.read) }
        panel.isHidden = true
        status.isHidden = false
        micRowView?.isHidden = false
        refresh()
    }

    /// Answer in your language; it goes out in theirs (turns the translate pill on).
    @objc private func replyTapped() {
        SharedPrefs.target = SharedPrefs.otherLanguage
        closePanel()
        micTapped()
    }

    @objc private func spaceTapped() { textDocumentProxy.insertText(" ") }
    @objc private func returnTapped() { textDocumentProxy.insertText("\n") }

    @objc private func deleteDown() {
        textDocumentProxy.deleteBackward()
        deleteTimer?.invalidate()
        deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            self?.deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { _ in
                self?.textDocumentProxy.deleteBackward()
            }
        }
    }

    @objc private func deleteUp() {
        deleteTimer?.invalidate()
        deleteTimer = nil
    }

    /// Keyboards get no public "open my app" call (extensionContext.open is for Today widgets).
    /// This walks the responder chain to the host UIApplication and calls its public
    /// open(_:options:completionHandler:). Not private API, but Apple could stop it working;
    /// if it does, the status line tells the user to open the app themselves.
    private func openApp(decode: Bool = false) {
        var responder: UIResponder? = self
        while let r = responder {
            if let app = r as? UIApplication {
                app.open(URL(string: decode ? "taosdictate://session?decode=1" : "taosdictate://session")!, options: [:]) { [weak self] ok in
                    if !ok { self?.status.text = L("keyboard.open_manually") }
                }
                return
            }
            responder = r.next
        }
        status.text = L("keyboard.open_manually")
    }
}

private extension UIFont {
    func withTraits(_ traits: UIFontDescriptor.SymbolicTraits) -> UIFont {
        guard let d = fontDescriptor.withSymbolicTraits(traits) else { return self }
        return UIFont(descriptor: d, size: 0)
    }
}
