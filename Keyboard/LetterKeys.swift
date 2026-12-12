import UIKit

/// The typing keys: letters (with ñ), numbers and punctuation. A letter goes in on touch-down;
/// holding a vowel, n, ? or ! offers its accented forms, and sliding picks one.
final class LetterKeys: UIView {
    /// Types text. `replacing` takes back the plain letter typed at the start of a hold.
    var onType: ((_ text: String, _ replacing: Bool) -> Void)?
    var onDeleteDown: (() -> Void)?
    var onDeleteUp: (() -> Void)?
    var onMic: (() -> Void)?
    /// A swipe across the letters: the path (in this view's points), the key layout, and the
    /// shift state, as "once" or "locked". The first letter was already typed on touch-down.
    var onSwipe: ((_ path: [CGPoint], _ layout: SwipeDecoder.Layout, _ shift: (once: Bool, locked: Bool)) -> Void)?

    private enum Shift { case off, once, locked }
    private var shift: Shift = .off { didSet { relabel() } }
    private var numbers = false
    private let globe: UIButton
    private let rows = UIStackView()
    private var letterKeys: [(button: UIButton, char: String)] = []
    private var shiftKey: UIButton?
    private var lastShiftTap = Date.distantPast
    private var popup: UIStackView?
    private var options: [String] = []
    private var picked = 0
    private var swipePath: [CGPoint] = []
    private let trail = CAShapeLayer()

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
        trail.strokeColor = Self.glowColor.withAlphaComponent(0.75).cgColor
        trail.fillColor = nil
        trail.lineWidth = 7
        trail.lineCap = .round
        trail.lineJoin = .round
        layer.addSublayer(trail)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(swiped(_:)))
        pan.cancelsTouchesInView = false
        pan.delaysTouchesBegan = false
        pan.delegate = self
        addGestureRecognizer(pan)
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
            b.addAction(UIAction { [weak self] _ in self?.tapped(char) }, for: .touchDown)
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
        b.addAction(UIAction { [weak self, weak b] _ in if let b { self?.glow(b) } }, for: .touchDown)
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
            // The plain letter is already in, in the case it was typed; match it.
            let upper = shift == .locked || key.configuration?.title != char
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
            onType?(choice, true)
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

    // MARK: Swipe

    /// Where each letter key sits, in this view's points.
    func swipeLayout() -> SwipeDecoder.Layout {
        var centers: [Character: CGPoint] = [:]
        var width: CGFloat = 0
        for (b, c) in letterKeys {
            guard let ch = c.first, ch.isLetter else { continue }
            let f = b.convert(b.bounds, to: self)
            centers[ch] = CGPoint(x: f.midX, y: f.midY)
            width = max(width, f.width)
        }
        return .init(centers: centers, keyWidth: width)
    }

    @objc private func swiped(_ g: UIPanGestureRecognizer) {
        let p = g.location(in: self)
        switch g.state {
        case .began:
            // Only from a letter, on the letter page, and not while picking an accent.
            let start = CGPoint(x: p.x - g.translation(in: self).x, y: p.y - g.translation(in: self).y)
            let onLetter = letterKeys.contains { $0.char.first?.isLetter == true && $0.button.convert($0.button.bounds, to: self).contains(start) }
            swipePath = !numbers && popup == nil && onLetter ? [start, p] : []
        case .changed:
            guard !swipePath.isEmpty else { return }
            if popup != nil { swipePath = []; drawTrail(); return }
            swipePath.append(p)
            drawTrail()
        case .ended:
            defer { swipePath = []; fadeTrail() }
            let layout = swipeLayout()
            guard popup == nil, swipePath.count >= 3,
                  SwipeDecoder.length(swipePath) >= 0.9 * layout.keyWidth else { return }
            onSwipe?(swipePath, layout, (shift == .once, shift == .locked))
            if shift == .once { shift = .off }
        default:
            swipePath = []
            fadeTrail()
        }
    }

    private func drawTrail() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trail.opacity = 1
        let path = UIBezierPath()
        if let f = swipePath.first {
            path.move(to: f)
            swipePath.dropFirst().forEach { path.addLine(to: $0) }
        }
        trail.path = swipePath.isEmpty ? nil : path.cgPath
        trail.zPosition = 10
        CATransaction.commit()
    }

    private func fadeTrail() {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.25)
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.swipePath.isEmpty else { return }
            self.trail.path = nil
        }
        trail.opacity = 0
        CATransaction.commit()
    }
}

extension LetterKeys: UIGestureRecognizerDelegate {
    /// The swipe watches alongside the keys and the accent holds; it doesn't take touches from them.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
