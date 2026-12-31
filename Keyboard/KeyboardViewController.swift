import UIKit

/// TAOS keyboard: tap the mic, talk, tap again — the text is typed into the field.
///
/// The keyboard records by itself (WebMic), up to two minutes, and sends the recording to
/// the TAOS server. Where it can't (Lockdown Mode, no permission or sign-in yet, or Apple
/// closes the way WebMic works), the TAOS app records instead: the first tap opens the app,
/// the user taps ◀ to come back, and later taps drive it from here. See KeyboardBridge.
final class KeyboardViewController: UIInputViewController {
    private let status = UILabel()
    private let mic = UIButton(type: .custom)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let stylePill = UIButton(type: .system)
    private let translatePill = UIButton(type: .system)
    private var globeButton: UIButton?
    private var letterGlobeButton: UIButton?
    private var deleteTimer: Timer?
    /// When the delete key went down; held long enough, it deletes whole words.
    private var deleteStart = Date.distantPast
    private var deleteTicks = 0
    /// What Clear all took out, for a few seconds of Undo (Liz, 2026-12-09).
    private var cleared: String?
    private var clearedTimer: Timer?
    private let undoBar = UIStackView()
    private var poll: Timer?
    /// We asked the app to stop and are waiting for text.
    private var waiting = false
    /// When the session was first seen gone while we were waiting (a call, iOS closed TAOS).
    private var lostSince: Date?
    private var heightConstraint: NSLayoutConstraint?
    /// The typing keys; they take the place of the mic, emoji and bottom rows.
    private var letters: LetterKeys?
    private var micViews: [UIView] = []
    private var typing = false
    private let speller = Speller()
    private let suggestBar = UIStackView()
    private var statusHeight: NSLayoutConstraint?
    /// The last autocorrection, undone by a delete straight after it.
    private var corrected: (from: String, to: String, after: String)?
    private var lastSpace = Date.distantPast

    /// What our own recording is doing. `off` leaves the screen to the app's session.
    private enum Local: Equatable { case off, starting, listening, working, note(String, until: Date) }
    private var local = Local.off
    private let webMic = WebMic()
    /// Recording here doesn't work on this phone, or we're signed out: the mic opens TAOS.
    private var useApp = false
    private var busyTries = 0
    private var onScreen = false
    /// The field the current dictation belongs to.
    private var field: UUID?
    private let recoverBar = UIStackView()
    private lazy var auth = AuthManager.makeClient(autoRefresh: false)
    /// The last dictation we typed, so a pill tap straight after can rewrite it in place.
    private struct Typed { let raw: String; let source: String; let text: String; let field: UUID?; let translated: Bool }
    private var lastTyped: Typed?
    private var spaceSlide: CaretSlide?
    private var rewriting: Task<Void, Never>?
    private static let maxSeconds = 120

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
    /// Screenshots in the app's -kbPreview: show the keyboard as it looks with Full Access on.
    override var hasFullAccess: Bool {
        ProcessInfo.processInfo.arguments.contains("-kbFullAccess") || super.hasFullAccess
    }
    #endif

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        onScreen = true
        // Emojis they typed on Apple's emoji keyboard since we were last up.
        RecentEmojis.learn(from: textDocumentProxy.documentContextBeforeInput ?? "")
        fillQuickRow()
        // Without Full Access the mic can't work, so open on the typing keys.
        if !hasFullAccess { setTyping(true) } else { SharedPrefs.keyboardReady = Date() }
        refresh()
        // Belt and braces: Darwin notifications can be missed while we're off screen.
        poll = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.refresh() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        poll?.invalidate(); poll = nil
        onScreen = false
        lastTyped = nil
        // Mid-dictation: the words so far are in the file, and recoverBar offers them next time.
        if local == .listening { keepForLater() }
        if local == .starting || local == .listening { local = .off }
        webMic.tearDown()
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
        // A long "You said" line ends in … rather than shrinking out of reach.
        status.minimumScaleFactor = 0.8
        status.lineBreakMode = .byTruncatingTail

        mic.layer.cornerRadius = 54
        mic.backgroundColor = Self.accent
        mic.tintColor = .white
        mic.setImage(UIImage(systemName: "mic.fill",
                             withConfiguration: UIImage.SymbolConfiguration(pointSize: 44, weight: .bold)), for: .normal)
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
            c.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 6, bottom: 8, trailing: 6)
            c.titleTextAttributesTransformer = .init { var a = $0; a.font = .systemFont(ofSize: 14, weight: .medium); return a }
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
        let abc = key("ABC", symbol: nil, action: #selector(showLetters))
        // The brand on the space bar, like Gboard; VoiceOver still says "space".
        let space = key("TAOS", symbol: nil, action: #selector(spaceTapped))
        space.accessibilityLabel = L("keyboard.space")
        spaceSlide = CaretSlide(on: space) { [weak self] n in self?.moveCaret(n) }
        let delete = key(nil, symbol: "delete.left", action: nil)
        delete.addTarget(self, action: #selector(deleteDown), for: .touchDown)
        delete.addTarget(self, action: #selector(deleteUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        let ret = key(nil, symbol: "return", action: #selector(returnTapped))
        // One tap empties the message, instead of holding delete through a long dictation.
        let clear = key(nil, symbol: "trash", action: #selector(clearAll))
        clear.accessibilityLabel = L("kb.clear_all")

        let quick = quickRow()

        // No hide key: after dismissKeyboard() the iPad brings back Apple's keyboard next time
        // (Tom's iPad mini, 2026-12-07). Swiping the page down keeps TAOS.
        let bottomRow = UIStackView(arrangedSubviews: [globe, abc, space, clear, delete, ret])
        bottomRow.spacing = 6
        // The space bar takes what the others leave.
        abc.configuration?.titleLineBreakMode = .byClipping
        abc.configuration?.contentInsets = .zero
        // Narrow enough that the space bar keeps ~80 pt on a 375 pt iPhone (SE), ~94 on a 16e.
        abc.widthAnchor.constraint(equalToConstant: 56).isActive = true
        globe.widthAnchor.constraint(equalToConstant: 46).isActive = true
        for b in [delete, ret] { b.widthAnchor.constraint(equalToConstant: 50).isActive = true }
        clear.widthAnchor.constraint(equalToConstant: 44).isActive = true

        for v in [status, micRow, quick, bottomRow] as [UIView] {
            v.setContentHuggingPriority(.required, for: .vertical)
            v.setContentCompressionResistancePriority(.required, for: .vertical)
        }
        // On the iPad's wide screen the pills stay near the mic instead of drifting to the edges.
        let micHolder = UIView()
        micRow.translatesAutoresizingMaskIntoConstraints = false
        micHolder.addSubview(micRow)
        let fullWidth = micRow.widthAnchor.constraint(equalTo: micHolder.widthAnchor)
        fullWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            micRow.centerXAnchor.constraint(equalTo: micHolder.centerXAnchor),
            micRow.topAnchor.constraint(equalTo: micHolder.topAnchor),
            micRow.bottomAnchor.constraint(equalTo: micHolder.bottomAnchor),
            micRow.widthAnchor.constraint(lessThanOrEqualToConstant: 560),
            micRow.widthAnchor.constraint(lessThanOrEqualTo: micHolder.widthAnchor),
            fullWidth,
        ])
        micHolder.setContentHuggingPriority(.required, for: .vertical)
        micHolder.setContentCompressionResistancePriority(.required, for: .vertical)
        micViews = [micHolder, quick, bottomRow]

        let letterGlobe = key(nil, symbol: "globe", action: nil)
        letterGlobe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        letterGlobeButton = letterGlobe
        let keys = LetterKeys(globe: letterGlobe)
        keys.isHidden = true
        keys.onType = { [weak self] text, replacing in
            guard let self else { return }
            self.typed(text, replacing: replacing)
        }
        keys.onDeleteDown = { [weak self] in self?.letterDelete() }
        keys.onDeleteUp = { [weak self] in self?.deleteUp() }
        keys.onMic = { [weak self] in self?.setTyping(false) }
        keys.onMoveCaret = { [weak self] n in self?.moveCaret(n) }
        letters = keys
        suggestBar.spacing = 6
        suggestBar.distribution = .fillEqually
        suggestBar.isHidden = true
        suggestBar.heightAnchor.constraint(equalToConstant: 32).isActive = true
        recoverBar.spacing = 6
        recoverBar.isHidden = true
        recoverBar.heightAnchor.constraint(equalToConstant: 32).isActive = true
        let insertIt = key(L("kb.unsent"), symbol: "arrow.down.doc", action: #selector(insertPending))
        insertIt.configuration?.imagePadding = 6
        insertIt.configuration?.titleLineBreakMode = .byTruncatingTail
        let drop = key(nil, symbol: "xmark", action: #selector(dropPending))
        drop.accessibilityLabel = L("kb.unsent_discard")
        drop.widthAnchor.constraint(equalToConstant: 44).isActive = true
        recoverBar.addArrangedSubview(insertIt)
        recoverBar.addArrangedSubview(drop)
        let undo = key(L("kb.clear_undo"), symbol: "arrow.uturn.backward", action: #selector(undoClear))
        undo.configuration?.imagePadding = 6
        undoBar.addArrangedSubview(undo)
        undoBar.isHidden = true
        undoBar.heightAnchor.constraint(equalToConstant: 32).isActive = true
        statusHeight = status.heightAnchor.constraint(equalToConstant: 32)

        let stack = UIStackView(arrangedSubviews: [status, undoBar, recoverBar, suggestBar, keys, micHolder, quick, bottomRow])
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),
            mic.widthAnchor.constraint(equalToConstant: 108),
            mic.heightAnchor.constraint(equalToConstant: 108),
            spinner.centerXAnchor.constraint(equalTo: mic.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: mic.centerYAnchor),
            stylePill.widthAnchor.constraint(equalTo: translatePill.widthAnchor),
            stylePill.widthAnchor.constraint(lessThanOrEqualTo: micRow.widthAnchor, multiplier: 0.32),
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
        setTyping(true)
    }

    private func setTyping(_ on: Bool) {
        typing = on
        if on && cleared != nil { endUndo() }
        letters?.isHidden = !on
        micViews.forEach { $0.isHidden = on }
        // The suggestions take the status line's place, at the same height, so no key moves.
        statusHeight?.isActive = on
        if on {
            speller.known.formUnion(SharedPrefs.words.map { $0.lowercased() })
            requestSupplementaryLexicon { [weak self] lexicon in
                let words = lexicon.entries.flatMap { [$0.userInput.lowercased(), $0.documentText.lowercased()] }
                DispatchQueue.main.async { self?.speller.known.formUnion(words) }
            }
        }
        updateShift()
        refresh()
        updateSuggestions()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        updateShift()
        updateSuggestions()
    }

    // MARK: Suggestions and autocorrect

    /// The word being typed, right before the cursor.
    private var currentWord: String {
        String((textDocumentProxy.documentContextBeforeInput ?? "").reversed()
            .prefix { $0.isLetter || $0 == "'" || $0 == "’" }.reversed())
    }

    /// Off where the field says so, and for emails and web addresses.
    private var correcting: Bool {
        if textDocumentProxy.autocorrectionType == .no { return false }
        return ![.emailAddress, .URL, .webSearch].contains(textDocumentProxy.keyboardType ?? .default)
    }

    private func check(_ word: String) -> (suggestions: [String], sure: String?) {
        guard correcting else { return ([], nil) }
        return speller.check(word, languages: [SharedPrefs.myLanguage, SharedPrefs.otherLanguage])
    }

    private func replaceWord(_ old: String, with new: String) {
        for _ in old { textDocumentProxy.deleteBackward() }
        textDocumentProxy.insertText(new)
    }

    private func typed(_ text: String, replacing: Bool) {
        corrected = nil
        lastTyped = nil
        if replacing { textDocumentProxy.deleteBackward() }
        let endsWord = text == " " || text == "\n" || [".", ",", "?", "!", ";", ":"].contains(text)
        let word = currentWord
        // A capital in mid-sentence is a name: suggest, don't change it.
        let name = word.first?.isUppercase == true && !atSentenceStart(beforeWord: word)
        if endsWord, !word.isEmpty, !name, let fix = check(word).sure {
            replaceWord(word, with: fix)
            corrected = (word, fix, text)
        }
        if text == " ", Date().timeIntervalSince(lastSpace) < 0.7,
           let before = textDocumentProxy.documentContextBeforeInput, before.hasSuffix(" "),
           let c = before.dropLast().last, c.isLetter || c.isNumber || c == ")" {
            textDocumentProxy.deleteBackward()
            textDocumentProxy.insertText(". ")
            lastSpace = .distantPast
        } else {
            textDocumentProxy.insertText(text)
            lastSpace = text == " " ? Date() : .distantPast
        }
        updateShift()
        updateSuggestions()
    }

    /// A delete straight after an autocorrection puts back what was typed, and leaves it alone from then on.
    private func letterDelete() {
        lastSpace = .distantPast
        lastTyped = nil
        if let c = corrected, (textDocumentProxy.documentContextBeforeInput ?? "").hasSuffix(c.to + c.after) {
            corrected = nil
            replaceWord(c.to + c.after, with: c.from + c.after)
            speller.known.insert(c.from.lowercased())
            updateSuggestions()
            return
        }
        corrected = nil
        deleteDown()
        updateSuggestions()
    }

    private func atSentenceStart(beforeWord word: String) -> Bool {
        let before = String((textDocumentProxy.documentContextBeforeInput ?? "").dropLast(word.count))
        return startsSentence(before)
    }

    private func startsSentence(_ before: String) -> Bool {
        before.isEmpty || before.hasSuffix("\n")
            || before.range(of: "[.!?…]\\s+$", options: .regularExpression) != nil
    }

    private func updateSuggestions() {
        let word = currentWord
        let found = typing && !word.isEmpty ? check(word).suggestions : []
        suggestBar.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for s in found {
            let b = key(s, symbol: nil, action: nil)
            b.configuration?.titleLineBreakMode = .byTruncatingTail
            b.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.replaceWord(self.currentWord, with: s)
                self.textDocumentProxy.insertText(" ")
                self.corrected = nil
                self.updateShift()
                self.updateSuggestions()
            }, for: .touchUpInside)
            suggestBar.addArrangedSubview(b)
        }
        suggestBar.isHidden = found.isEmpty
        status.isHidden = !found.isEmpty || !recoverBar.isHidden
    }

    private func updateShift() {
        guard typing else { return }
        let wanted = textDocumentProxy.autocapitalizationType ?? .sentences
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        letters?.updateShift(sentenceStart: wanted != .none && startsSentence(before))
    }

    // MARK: State

    private func refresh() {
        updatePills()

        guard hasFullAccess else {
            setMic(.idle, enabled: false)
            status.text = L("keyboard.need_full_access")
            return
        }

        if case let .note(_, until) = local, Date() >= until { local = .off }
        let offer = local == .off && !typing && PendingDictation.current() != nil
        if recoverBar.isHidden == offer {
            recoverBar.isHidden = !offer
            if !typing { status.isHidden = offer }
        }
        if !undoBar.isHidden { status.isHidden = true; recoverBar.isHidden = true }
        switch local {
        case .off:
            break
        case .starting:
            setMic(.working)
            status.text = L("kb.starting")
            return
        case .listening:
            let s = Int(webMic.seconds), left = Self.maxSeconds - s
            setMic(.listening)
            status.text = left > 15
                ? String(format: L("kb.listening"), s / 60, s % 60)
                : String(format: L("kb.stops_in"), s / 60, s % 60, max(left, 0))
            if left <= 0 { finishLocal() }
            return
        case .working:
            setMic(.working)
            status.text = L("speak.working")
            return
        case let .note(text, _):
            setMic(.idle)
            status.text = text
            return
        }

        if let text = KeyboardBridge.takeResult() {
            insert(text)
            waiting = false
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
            status.text = L("speak.working")
        case .error:
            setMic(.idle)
            waiting = false
            status.text = KeyboardBridge.error ?? L("kb.tap_to_talk")
        case .idle:
            setMic(.idle)
            if alive || (canRecordHere && auth.currentSession != nil) {
                // After a translated dictation, what was said, in place of "tap to talk" — never
                // typed into the chat. Gone with the first key, like the rewrite (2026-12-06).
                if let t = lastTyped, t.translated, SharedPrefs.showSaid {
                    status.text = String(format: L("kb.you_said"), t.raw)
                } else {
                    status.text = L("kb.tap_to_talk")
                }
            } else {
                status.text = L(blockedReason)
            }
        }
    }

    private enum MicLook { case idle, listening, working }
    private func setMic(_ look: MicLook, enabled: Bool = true) {
        mic.isEnabled = enabled && look != .working
        mic.alpha = enabled ? 1 : 0.4
        // Orange throughout; while listening it breathes, like the keys' glow.
        mic.backgroundColor = Self.accent
        if look == .listening {
            if mic.layer.animation(forKey: "pulse") == nil {
                mic.layer.shadowColor = Self.accent.cgColor
                mic.layer.shadowOffset = .zero
                let radius = CABasicAnimation(keyPath: "shadowRadius")
                radius.fromValue = 6; radius.toValue = 22
                let glow = CABasicAnimation(keyPath: "shadowOpacity")
                glow.fromValue = 0.35; glow.toValue = 0.95
                let pulse = CAAnimationGroup()
                pulse.animations = [radius, glow]
                pulse.duration = 1.1
                pulse.autoreverses = true
                pulse.repeatCount = .infinity
                pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                mic.layer.add(pulse, forKey: "pulse")
            }
        } else {
            mic.layer.removeAnimation(forKey: "pulse")
            mic.layer.shadowOpacity = 0
        }
        mic.imageView?.alpha = look == .working ? 0 : 1
        let icon = look == .listening ? "stop.fill" : "mic.fill"
        mic.setImage(UIImage(systemName: icon,
                             withConfiguration: UIImage.SymbolConfiguration(pointSize: 44, weight: .bold)), for: .normal)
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
        switch local {
        case .listening: finishLocal(); return
        case .starting, .working: return
        case .off, .note: local = .off
        }
        if KeyboardBridge.sessionAlive && KeyboardBridge.phase == .listening {
            waiting = true
            DarwinNotify.post(KeyboardBridge.Note.stop)
            setMic(.working)
            status.text = L("speak.working")
            return
        }
        // The app is already listening for us: let it, so two microphones don't fight.
        if !KeyboardBridge.sessionAlive, !waiting, canRecordHere, auth.currentSession != nil {
            startLocal()
            return
        }
        recordInApp()
    }

    private func recordInApp() {
        KeyboardBridge.requestID = UUID().uuidString
        if KeyboardBridge.sessionAlive {
            DarwinNotify.post(KeyboardBridge.Note.start)
            setMic(.listening)
            status.text = String(format: L("kb.listening"), 0, 0)
        } else {
            // App Review 4.4.1: a keyboard may not open other apps. Say what to do instead.
            setMic(.idle)
            status.text = L(blockedReason)
        }
    }

    /// Why the mic can't record here, as the string key the status line shows.
    private var blockedReason: String {
        if auth.currentSession == nil { return "kb.sign_in_first" }
        if !SharedPrefs.aiConsent { return "kb.finish_setup" }
        if !SharedPrefs.micGranted { return "kb.allow_mic" }
        return "kb.record_in_app"
    }

    // MARK: Recording here

    private var canRecordHere: Bool { !useApp && SharedPrefs.micGranted && SharedPrefs.aiConsent }

    /// Asked for by selector: Swift would crash on the nil some apps give.
    private var fieldNow: UUID? {
        (textDocumentProxy as? NSObjectProtocol)?
            .perform(#selector(getter: UITextDocumentProxy.documentIdentifier))?.takeUnretainedValue() as? UUID
    }

    private func startLocal() {
        lastTyped = nil
        local = .starting
        field = fieldNow
        webMic.onStarted = { [weak self] in
            guard let self else { return }
            self.busyTries = 0
            PendingDictation(source: SharedPrefs.myLanguage, style: SharedPrefs.style, target: SharedPrefs.target).save()
            self.local = .listening
            self.refresh()
        }
        webMic.onFailed = { [weak self] why in
            guard let self else { return }
            self.local = .off
            self.busyTries += 1
            if why == .unavailable || self.busyTries > 1 {
                self.useApp = why == .unavailable
                self.busyTries = 0
                self.recordInApp()
            } else {
                self.note(L("kb.mic_busy"))
            }
        }
        // A call or another app took the mic: send what was heard.
        webMic.onCut = { [weak self] in self?.finishLocal() }
        webMic.start(in: view)
        refresh()
    }

    private func note(_ text: String) {
        local = .note(text, until: Date().addingTimeInterval(4))
        refresh()
    }

    /// The style and language as they are now: the pills may have changed while talking.
    private func keepForLater() {
        PendingDictation(source: SharedPrefs.myLanguage, style: SharedPrefs.style, target: SharedPrefs.target).save()
    }

    private func finishLocal() {
        guard local == .listening else { return }
        webMic.stop()
        keepForLater()
        guard let p = PendingDictation.current() else { note(L("error.too_short")); return }
        // Long enough to have heard something, yet nothing but silence: the mic isn't reaching
        // this keyboard. Don't send it (the server would say "Nothing was heard"); point to the app.
        if webMic.seconds >= 1.5, !webMic.heardSound {
            PendingDictation.clear()
            SharedPrefs.keyboardSilent = true
            useApp = true
            local = .note(L("kb.silent"), until: Date().addingTimeInterval(8))
            refresh()
            return
        }
        if webMic.heardSound { SharedPrefs.keyboardSilent = false }
        send(p)
    }

    @objc private func insertPending() {
        guard local == .off, let p = PendingDictation.current() else { return }
        if let text = p.text {
            insert(text)
            PendingDictation.clear()
            refresh()
            return
        }
        field = fieldNow
        send(p)
    }

    @objc private func dropPending() {
        PendingDictation.clear()
        refresh()
    }

    private func send(_ p: PendingDictation) {
        local = .working
        refresh()
        let api = DictateAPI(tokens: SupabaseTokens(client: auth))
        Task { @MainActor in
            do {
                let audio = try await Task.detached { try WebMic.writeM4A() }.value
                defer { try? FileManager.default.removeItem(at: audio) }
                let r = try await api.speak(audio: audio, source: p.source,
                                            style: DictateStyle(rawValue: p.style) ?? .professional, target: p.target)
                SharedResult.save(r.styled)
                // Never type into a different chat than the one it was spoken for.
                if onScreen, field == fieldNow {
                    let typed = insert(r.styled)
                    lastTyped = Typed(raw: r.raw, source: p.source, text: typed, field: field, translated: p.target != nil)
                    PendingDictation.clear()
                } else {
                    var done = p
                    done.text = r.styled
                    done.save()
                }
                local = .off
                refresh()
            } catch {
                let e = error as? DictateError
                if e == .nothingHeard { PendingDictation.clear() }
                if e == .signedOut { useApp = true }
                note(e?.errorDescription ?? L("error.network"))
            }
        }
    }

    @objc private func cycleStyle() {
        let i = Self.styles.firstIndex(of: SharedPrefs.style) ?? 1
        SharedPrefs.style = Self.styles[(i + 1) % Self.styles.count]
        pillChanged()
    }

    @objc private func toggleTranslate() {
        SharedPrefs.target = SharedPrefs.target == nil ? SharedPrefs.otherLanguage : nil
        pillChanged()
    }

    /// Straight after a dictation, a pill tap rewrites what we just typed: the same words, in the
    /// new style or language, without recording again. Anything else in the field is left alone.
    private func pillChanged() {
        updatePills()
        guard let t = lastTyped else { return }
        switch local {
        case .off, .note: break
        case .working where rewriting != nil: rewriting?.cancel()
        default: return
        }
        let style = DictateStyle(rawValue: SharedPrefs.style) ?? .professional, target = SharedPrefs.target
        local = .working
        refresh()
        let api = DictateAPI(tokens: SupabaseTokens(client: auth))
        rewriting = Task { @MainActor in
            do {
                let r = try await api.restyle(raw: t.raw, style: style, source: t.source, target: target)
                guard !Task.isCancelled else { return }
                rewriting = nil
                guard onScreen, lastTyped?.text == t.text, fieldNow == t.field,
                      textDocumentProxy.selectedText?.isEmpty ?? true,
                      Rewrite.canReplace(before: textDocumentProxy.documentContextBeforeInput ?? "", typed: t.text)
                else {
                    lastTyped = nil
                    note(L("kb.rewrite_left"))
                    return
                }
                for _ in t.text { textDocumentProxy.deleteBackward() }
                let typed = insert(r.styled)
                lastTyped = Typed(raw: t.raw, source: t.source, text: typed, field: t.field, translated: target != nil)
                SharedResult.save(r.styled)
                local = .off
                refresh()
            } catch {
                guard !Task.isCancelled else { return }
                rewriting = nil
                note((error as? DictateError)?.errorDescription ?? L("error.network"))
            }
        }
    }

    /// Types the text, adding a space if it would otherwise run into the previous word.
    /// Returns exactly what went into the field.
    @discardableResult
    private func insert(_ text: String) -> String {
        lastTyped = nil
        var t = text
        if let before = textDocumentProxy.documentContextBeforeInput, let lastChar = before.last,
           !lastChar.isWhitespace, !(t.first?.isWhitespace ?? true) {
            t = " " + t
        }
        textDocumentProxy.insertText(t)
        RecentEmojis.learn(from: text)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        return t
    }

    /// Moves the cursor n characters (from the space-bar slide), stopping at the ends.
    /// Counted in whole characters, so an emoji is one step, not two.
    private func moveCaret(_ n: Int) {
        lastTyped = nil
        let proxy = textDocumentProxy
        if n < 0 {
            let before = Array(proxy.documentContextBeforeInput ?? "")
            let chars = before.suffix(min(-n, before.count))
            let units = chars.reduce(0) { $0 + String($1).utf16.count }
            if units > 0 { proxy.adjustTextPosition(byCharacterOffset: -units) }
        } else {
            let after = Array(proxy.documentContextAfterInput ?? "")
            let chars = after.prefix(min(n, after.count))
            let units = chars.reduce(0) { $0 + String($1).utf16.count }
            if units > 0 { proxy.adjustTextPosition(byCharacterOffset: units) }
        }
    }

    @objc private func spaceTapped() { lastTyped = nil; textDocumentProxy.insertText(" ") }
    @objc private func returnTapped() { lastTyped = nil; textDocumentProxy.insertText("\n") }

    @objc private func deleteDown() {
        lastTyped = nil
        textDocumentProxy.deleteBackward()
        deleteTimer?.invalidate()
        deleteStart = Date()
        deleteTicks = 0
        deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            self?.deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { _ in
                guard let self else { return }
                // Held past about a second and a half, a word at a time, like Apple's keyboard.
                if Date().timeIntervalSince(self.deleteStart) < 1.5 {
                    self.textDocumentProxy.deleteBackward()
                } else {
                    self.deleteTicks += 1
                    if self.deleteTicks % 2 == 0 { self.deleteWord() }
                }
            }
        }
    }

    /// Deletes the word before the cursor and the spaces after it.
    private func deleteWord() {
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        let spaces = before.reversed().prefix { $0.isWhitespace }.count
        let word = before.dropLast(spaces).reversed().prefix { !$0.isWhitespace }.count
        for _ in 0..<max(spaces + word, 1) { textDocumentProxy.deleteBackward() }
    }

    /// Empties the field: the cursor goes to the end, then everything before it is deleted.
    /// The proxy only shows some of the text at a time (in some apps one paragraph, stopping at
    /// a line break) and may catch up a moment later, so it goes in rounds, stepping over line
    /// breaks, until there's nothing on either side of the cursor (Tom, 2026-12-31: it left some).
    @objc private func clearAll() {
        lastTyped = nil
        corrected = nil
        let proxy = textDocumentProxy
        Task { @MainActor [weak self] in
            let pause: UInt64 = 30_000_000
            var after = "", before = ""
            for _ in 0..<5 {
                // To the very end: past each piece the proxy shows, and over line breaks it hides
                // (a blank line, like the one "Send both languages" puts in, is two of them).
                var hidden = 0
                for _ in 0..<400 {
                    if let a = proxy.documentContextAfterInput, !a.isEmpty {
                        after += String(repeating: "\n", count: hidden) + a
                        hidden = 0
                        proxy.adjustTextPosition(byCharacterOffset: a.utf16.count)
                        try? await Task.sleep(nanoseconds: pause)
                        continue
                    }
                    if hidden >= 3 { break }
                    let was = proxy.documentContextBeforeInput ?? ""
                    proxy.adjustTextPosition(byCharacterOffset: 1)
                    try? await Task.sleep(nanoseconds: pause)
                    let now = proxy.documentContextBeforeInput ?? ""
                    if now != was && !now.isEmpty {
                        after += String(repeating: "\n", count: hidden) + String(now.suffix(1))
                        hidden = 0
                    } else {
                        hidden += 1
                    }
                }
                // Then delete backwards until nothing is left, giving a slow app time to catch up.
                hidden = 0
                for _ in 0..<400 {
                    let b = proxy.documentContextBeforeInput ?? ""
                    if b.isEmpty {
                        // Line breaks the proxy doesn't show: a few more deletes take them.
                        if hidden >= 3 { break }
                        proxy.deleteBackward()
                        hidden += 1
                        try? await Task.sleep(nanoseconds: pause)
                        continue
                    }
                    before = b + String(repeating: "\n", count: hidden) + before
                    hidden = 0
                    for _ in 0..<b.count { proxy.deleteBackward() }
                    var waited = 0
                    repeat {
                        try? await Task.sleep(nanoseconds: pause)
                        waited += 1
                    } while (proxy.documentContextBeforeInput ?? "") == b && waited < 10
                    if (proxy.documentContextBeforeInput ?? "") == b { break } // the field won't delete
                }
                let left = (proxy.documentContextBeforeInput ?? "") + (proxy.documentContextAfterInput ?? "")
                if left.isEmpty { break }
            }
            let gone = before + after
            guard let self, !gone.isEmpty else { return }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            self.cleared = gone
            self.undoBar.isHidden = false
            self.refresh()
            self.clearedTimer?.invalidate()
            self.clearedTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
                self?.endUndo()
            }
        }
    }

    /// Puts the text back, if the field is still empty.
    @objc private func undoClear() {
        if let text = cleared,
           (textDocumentProxy.documentContextBeforeInput ?? "").isEmpty,
           (textDocumentProxy.documentContextAfterInput ?? "").isEmpty {
            textDocumentProxy.insertText(text)
        }
        endUndo()
    }

    private func endUndo() {
        clearedTimer?.invalidate()
        clearedTimer = nil
        cleared = nil
        undoBar.isHidden = true
        status.isHidden = false
        refresh()
    }

    @objc private func deleteUp() {
        deleteTimer?.invalidate()
        deleteTimer = nil
    }
}
