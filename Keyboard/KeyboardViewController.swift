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

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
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
        let space = key(L("keyboard.space"), symbol: nil, action: #selector(spaceTapped))
        let delete = key(nil, symbol: "delete.left", action: nil)
        delete.addTarget(self, action: #selector(deleteDown), for: .touchDown)
        delete.addTarget(self, action: #selector(deleteUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        let ret = key(nil, symbol: "return", action: #selector(returnTapped))

        let quick = quickRow()

        let bottomRow = UIStackView(arrangedSubviews: [globe, abc, space, delete, ret])
        bottomRow.spacing = 6
        space.widthAnchor.constraint(greaterThanOrEqualTo: bottomRow.widthAnchor, multiplier: 0.34).isActive = true

        for v in [status, micRow, quick, bottomRow] as [UIView] {
            v.setContentHuggingPriority(.required, for: .vertical)
            v.setContentCompressionResistancePriority(.required, for: .vertical)
        }
        micViews = [micRow, quick, bottomRow]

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
        letters = keys
        suggestBar.spacing = 6
        suggestBar.distribution = .fillEqually
        suggestBar.isHidden = true
        suggestBar.heightAnchor.constraint(equalToConstant: 32).isActive = true
        statusHeight = status.heightAnchor.constraint(equalToConstant: 32)

        let stack = UIStackView(arrangedSubviews: [status, suggestBar, keys, micRow, quick, bottomRow])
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
        status.isHidden = !found.isEmpty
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
            status.text = L(alive ? "kb.tap_to_talk" : "kb.tap_to_start")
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
    private func openApp() {
        var responder: UIResponder? = self
        while let r = responder {
            if let app = r as? UIApplication {
                app.open(URL(string: "taosdictate://session")!, options: [:]) { [weak self] ok in
                    if !ok { self?.status.text = L("keyboard.open_manually") }
                }
                return
            }
            responder = r.next
        }
        status.text = L("keyboard.open_manually")
    }
}
