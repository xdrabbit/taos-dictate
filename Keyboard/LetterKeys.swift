import UIKit

/// The typing keys: letters (with ñ), numbers and punctuation. Like Apple's keyboard, a letter
/// goes in when the finger lifts, and sliding before the lift moves to the key under the finger
/// (Tom, 2026-12-30). Holding a vowel, n, ? or ! offers its accented forms, and sliding picks one.
final class LetterKeys: UIView {
    /// Types text. `replacing` takes back the plain letter typed at the start of a hold.
    var onType: ((_ text: String, _ replacing: Bool) -> Void)?
    var onDeleteDown: (() -> Void)?
    var onDeleteUp: (() -> Void)?
    var onMic: (() -> Void)?
    /// Slide on the space bar: move the cursor this many characters (negative is left).
    var onMoveCaret: ((Int) -> Void)?
    private var spaceSlide: CaretSlide?

    private enum Shift { case off, once, locked }
    private var shift: Shift = .off { didSet { relabel() } }
    private var numbers = false
    private let globe: UIButton
    private let rows = UIStackView()
    private var letterKeys: [(button: UIButton, char: String)] = []
    private var shiftKey: UIButton?
    private var lastShiftTap = Date.distantPast
    private var popup: UIStackView?
    /// The letter under the finger, shown above the key while it's held down (like Apple's).
    private var callout: UIView?
    /// The key down now: where the touch started, and the key under the finger, typed on lift.
    private var pending: (origin: UIButton, key: UIButton, char: String)?
    private var options: [String] = []
    private var picked = 0

    private static let accents: [String: [String]] = [
        "a": ["á", "à", "ä", "ã"], "e": ["é", "è", "ë"], "i": ["í", "ì", "ï"], "o": ["ó", "ò", "ö", "õ"],
        "u": ["ú", "ü", "ù"], "n": ["ñ"], "c": ["ç"], "?": ["¿"], "!": ["¡"],
    ]

    init(globe: UIButton) {
        self.globe = globe
        super.init(frame: .zero)
        rows.axis = .vertical
        rows.spacing = 8
        rows.distribution = .fillEqually
        rows.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rows)
        NSLayoutConstraint.activate([
            rows.leadingAnchor.constraint(equalTo: leadingAnchor), rows.trailingAnchor.constraint(equalTo: trailingAnchor),
            rows.topAnchor.constraint(equalTo: topAnchor), rows.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        rebuild()
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Capital at the start of a sentence, when the field wants it. Caps lock is left alone.
    func updateShift(sentenceStart: Bool) {
        guard shift != .locked else { return }
        let want: Shift = sentenceStart ? .once : .off
        if want != shift { shift = want }
    }

    // MARK: Layout

    private func rebuild() {
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        letterKeys = []
        shiftKey = nil
        if numbers {
            rows.addArrangedSubview(charRow("1234567890"))
            rows.addArrangedSubview(charRow("-/:;()$&@\""))
            rows.addArrangedSubview(charRow(".,?!'¿¡#+", trailing: deleteKey()))
        } else {
            rows.addArrangedSubview(charRow("qwertyuiop"))
            rows.addArrangedSubview(charRow("asdfghjklñ"))
            let s = special(symbol: "shift") { [weak self] in self?.shiftTapped() }
            s.accessibilityLabel = "Shift"
            shiftKey = s
            rows.addArrangedSubview(charRow("zxcvbnm", leading: s, trailing: deleteKey()))
        }
        let mic = special(symbol: "mic.fill") { [weak self] in self?.onMic?() }
        mic.configuration?.baseBackgroundColor = UIColor(red: 0.86, green: 0.38, blue: 0.20, alpha: 1)
        mic.configuration?.baseForegroundColor = .white
        mic.accessibilityLabel = L("speak.start")
        let page = special(title: numbers ? "ABC" : "123") { [weak self] in
            guard let self else { return }
            self.numbers.toggle()
            self.rebuild()
        }
        // The brand on the space bar, like Gboard; VoiceOver still says "space".
        let space = special(title: "TAOS") { [weak self] in self?.type(" ") }
        space.accessibilityLabel = L("keyboard.space")
        space.configuration?.baseBackgroundColor = .systemBackground
        spaceSlide = CaretSlide(on: space) { [weak self] n in self?.onMoveCaret?(n) }
        let ret = special(symbol: "return") { [weak self] in self?.type("\n") }
        let bottom = UIStackView(arrangedSubviews: [page, globe, mic, space, ret])
        bottom.spacing = 6
        // One line, always: "ABC" wrapped in a 50-point key.
        page.configuration?.titleLineBreakMode = .byClipping
        page.configuration?.titleTextAttributesTransformer = .init { var a = $0; a.font = .systemFont(ofSize: 17); return a }
        page.widthAnchor.constraint(equalToConstant: 68).isActive = true
        for b in [globe, mic, ret] { b.widthAnchor.constraint(equalToConstant: 50).isActive = true }
        rows.addArrangedSubview(bottom)
        relabel()
    }

    private func charRow(_ chars: String, leading: UIButton? = nil, trailing: UIButton? = nil) -> UIView {
        let keys = chars.map { c -> UIButton in
            let char = String(c)
            let b = button(title: char, background: .systemBackground)
            b.addTarget(self, action: #selector(keyDown(_:_:)), for: .touchDown)
            b.addTarget(self, action: #selector(keyMoved(_:_:)), for: [.touchDragInside, .touchDragOutside])
            b.addTarget(self, action: #selector(keyUp(_:_:)), for: [.touchUpInside, .touchUpOutside])
            b.addTarget(self, action: #selector(keyCancelled(_:_:)), for: .touchCancel)
            if Self.accents[char] != nil {
                let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
                hold.minimumPressDuration = 0.35
                hold.cancelsTouchesInView = false
                hold.name = char
                b.addGestureRecognizer(hold)
            }
            letterKeys.append((b, char))
            return b
        }
        let mid = UIStackView(arrangedSubviews: keys)
        mid.spacing = 5
        mid.distribution = .fillEqually
        let row = UIStackView(arrangedSubviews: [leading, mid, trailing].compactMap { $0 })
        row.spacing = 8
        for b in [leading, trailing].compactMap({ $0 }) { b.widthAnchor.constraint(equalToConstant: 42).isActive = true }
        return row
    }

    private func button(title: String? = nil, symbol: String? = nil, background: UIColor) -> UIButton {
        var c = UIButton.Configuration.filled()
        c.title = title
        c.image = symbol.flatMap { UIImage(systemName: $0) }
        c.baseBackgroundColor = background
        c.baseForegroundColor = .label
        c.cornerStyle = .medium
        c.contentInsets = .zero
        if title?.count == 1 {
            c.titleTextAttributesTransformer = .init { var a = $0; a.font = .systemFont(ofSize: 21); return a }
        }
        let b = UIButton(configuration: c)
        b.addAction(UIAction { [weak self, weak b] _ in
            guard let self, let b else { return }
            if self.pending?.origin !== b { self.commitPending() }
            self.glow(b)
        }, for: .touchDown)
        return b
    }

    /// TAOS's touch: a key lights up in the TAOS orange, like an ember, and fades.
    private static let glowColor = UIColor(red: 0.86, green: 0.38, blue: 0.20, alpha: 1)

    private func glow(_ key: UIView) {
        let v = UIView(frame: key.convert(key.bounds, to: self))
        v.isUserInteractionEnabled = false
        v.backgroundColor = Self.glowColor.withAlphaComponent(0.45)
        v.layer.cornerRadius = 8
        v.layer.shadowColor = Self.glowColor.cgColor
        v.layer.shadowOffset = .zero
        v.layer.shadowRadius = 12
        v.layer.shadowOpacity = 0.9
        if let popup { insertSubview(v, belowSubview: popup) } else { addSubview(v) }
        UIView.animate(withDuration: 1.0, delay: 0.05, options: [.curveEaseOut, .allowUserInteraction]) {
            v.alpha = 0
        } completion: { _ in v.removeFromSuperview() }
    }

    private func special(title: String? = nil, symbol: String? = nil, action: @escaping () -> Void) -> UIButton {
        let b = button(title: title, symbol: symbol, background: .systemGray4)
        b.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return b
    }

    private func deleteKey() -> UIButton {
        let b = button(symbol: "delete.left", background: .systemGray4)
        b.accessibilityLabel = "Delete"
        b.addAction(UIAction { [weak self] _ in self?.onDeleteDown?() }, for: .touchDown)
        b.addAction(UIAction { [weak self] _ in self?.onDeleteUp?() }, for: [.touchUpInside, .touchUpOutside, .touchCancel])
        return b
    }

    private func relabel() {
        for (b, c) in letterKeys { b.configuration?.title = cased(c) }
        let name = shift == .locked ? "capslock.fill" : shift == .once ? "shift.fill" : "shift"
        shiftKey?.configuration?.image = UIImage(systemName: name)
    }

    // MARK: Typing

    private func cased(_ s: String) -> String { shift == .off ? s : s.uppercased() }

    private func tapped(_ char: String) { type(cased(char)) }

    @objc private func keyDown(_ b: UIButton, _ e: UIEvent) {
        commitPending()
        guard let char = letterKeys.first(where: { $0.button === b })?.char else { return }
        pending = (b, b, char)
        showCallout(over: b)
    }

    /// Sliding with the finger still down: the key under it is the one that will go in.
    @objc private func keyMoved(_ b: UIButton, _ e: UIEvent) {
        guard let p = pending, p.origin === b, popup == nil, let t = e.touches(for: b)?.first else { return }
        let pt = t.location(in: self)
        guard let k = letterKeys.first(where: { $0.button.convert($0.button.bounds, to: self).contains(pt) }),
              k.button !== p.key else { return }
        pending = (b, k.button, k.char)
        showCallout(over: k.button)
    }

    @objc private func keyUp(_ b: UIButton, _ e: UIEvent) {
        if pending?.origin === b { commitPending() }
    }

    @objc private func keyCancelled(_ b: UIButton, _ e: UIEvent) {
        guard pending?.origin === b else { return }
        pending = nil
        hideCallout()
    }

    private func commitPending() {
        guard let p = pending else { return }
        pending = nil
        hideCallout()
        tapped(p.char)
    }

    private func type(_ text: String) {
        onType?(text, false)
        if shift == .once && text != " " && text != "\n" { shift = .off }
    }

    private func shiftTapped() {
        let double = Date().timeIntervalSince(lastShiftTap) < 0.35
        lastShiftTap = Date()
        shift = double ? .locked : (shift == .off ? .once : .off)
    }

    @objc private func held(_ g: UILongPressGestureRecognizer) {
        guard let key = g.view as? UIButton, let char = g.name, let forms = Self.accents[char] else { return }
        switch g.state {
        case .began:
            // The accent picker takes over: the plain letter isn't typed on lift.
            if pending?.origin === key { pending = nil }
            hideCallout()
            let upper = shift != .off
            options = forms.map { upper ? $0.uppercased() : $0 }
            picked = 0
            showPopup(over: key)
        case .changed:
            guard let popup else { return }
            let x = g.location(in: popup).x
            picked = min(max(Int(x / max(popup.bounds.width / CGFloat(options.count), 1)), 0), options.count - 1)
            highlight()
        case .ended:
            let choice = options[picked]
            hidePopup()
            type(choice)
        default:
            hidePopup()
        }
    }

    private func showPopup(over key: UIView) {
        let p = UIStackView(arrangedSubviews: options.map { o in
            let l = UILabel()
            l.text = o
            l.font = .systemFont(ofSize: 24)
            l.textAlignment = .center
            l.layer.cornerRadius = 8
            l.clipsToBounds = true
            return l
        })
        p.distribution = .fillEqually
        p.backgroundColor = .systemBackground
        p.layer.cornerRadius = 10
        p.layer.shadowOpacity = 0.25
        p.layer.shadowRadius = 6
        let frame = key.convert(key.bounds, to: self)
        let w = CGFloat(options.count) * 44
        p.frame = CGRect(x: min(max(frame.midX - w / 2, 0), bounds.width - w), y: frame.minY - 50, width: w, height: 48)
        addSubview(p)
        popup = p
        highlight()
    }

    private func highlight() {
        for (i, v) in (popup?.arrangedSubviews ?? []).enumerated() {
            v.backgroundColor = i == picked ? .systemBlue : .clear
            (v as? UILabel)?.textColor = i == picked ? .white : .label
        }
    }

    private func hidePopup() { popup?.removeFromSuperview(); popup = nil }

    // MARK: The letter above the finger

    private func showCallout(over key: UIButton) {
        hideCallout()
        guard let text = key.configuration?.title else { return }
        let frame = key.convert(key.bounds, to: self)
        let w = max(frame.width + 18, 44)
        let h: CGFloat = 56
        // Half a finger above the key so the finger doesn't hide it (Tom, 2026-12-31), but never
        // above the top of the keyboard, where iOS would cut it off (the top row rises less).
        let keyboardTop = -convert(CGPoint.zero, to: nil).y + 2
        let bubble = UIView(frame: CGRect(x: min(max(frame.midX - w / 2, 0), bounds.width - w),
                                          y: max(frame.minY - h - 16, keyboardTop), width: w, height: h))
        bubble.isUserInteractionEnabled = false
        bubble.backgroundColor = .systemBackground
        bubble.layer.cornerRadius = 10
        bubble.layer.shadowColor = UIColor.black.cgColor
        bubble.layer.shadowOpacity = 0.3
        bubble.layer.shadowRadius = 4
        bubble.layer.shadowOffset = CGSize(width: 0, height: 1)
        bubble.layer.borderWidth = 1.5
        bubble.layer.borderColor = Self.glowColor.cgColor
        let l = UILabel(frame: bubble.bounds)
        l.text = text
        l.font = .systemFont(ofSize: 32)
        l.textAlignment = .center
        l.textColor = .label
        bubble.addSubview(l)
        addSubview(bubble)
        callout = bubble
    }

    private func hideCallout() { callout?.removeFromSuperview(); callout = nil }
}

/// Slide a finger along the space bar to move the cursor through the text, like Apple's
/// (Tom, 2026-12-30). A tap still types a space; once the finger slides, no space goes in.
final class CaretSlide: NSObject {
    private let move: (Int) -> Void
    private var used: CGFloat = 0
    /// Points of slide per character.
    private static let step: CGFloat = 8

    init(on key: UIButton, move: @escaping (Int) -> Void) {
        self.move = move
        super.init()
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.cancelsTouchesInView = true   // the space's touch-up never comes, so no space
        key.addGestureRecognizer(pan)
    }

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        let x = g.translation(in: g.view).x
        switch g.state {
        case .began:
            used = 0
            UISelectionFeedbackGenerator().selectionChanged()
        case .changed:
            let n = Int((x - used) / Self.step)
            guard n != 0 else { return }
            used += CGFloat(n) * Self.step
            move(n)
            UISelectionFeedbackGenerator().selectionChanged()
        default:
            break
        }
    }
}
