import AppKit
import SwiftUI

/// Watches the Right Option key from any app (needs Accessibility).
/// Right Option alone is the talk key; any other key while it's down cancels,
/// so ⌥-shortcuts and accented letters still work. Also reports Shift presses
/// (switch the output language while listening) and Escape (stop without typing).
/// Global monitors only watch: Shift and Escape still reach the app in front.
final class HotkeyMonitor {
    /// Right Option. NX_DEVICERALTKEYMASK tells it apart from Left Option.
    private static let keyCode: UInt16 = 61
    private static let rightOptionMask: UInt = 0x40
    private static let shiftKeyCodes: Set<UInt16> = [56, 60] // Left, Right Shift
    private static let escapeKeyCode: UInt16 = 53

    private var monitors: [Any] = []
    private var isDown = false

    /// onDown/onUp get the key event's own time (seconds since boot), so a tap is measured
    /// by when the key really went up, not by when the main thread got to it.
    init(onDown: @escaping (TimeInterval) -> Void, onUp: @escaping (TimeInterval) -> Void, onCancel: @escaping () -> Void,
         onShift: @escaping () -> Void, onEscape: @escaping () -> Void) {
        let flags: (NSEvent) -> Void = { [weak self] e in
            guard let self else { return }
            if Self.shiftKeyCodes.contains(e.keyCode) {
                if e.modifierFlags.contains(.shift) { DispatchQueue.main.async { onShift() } }
                return
            }
            guard e.keyCode == Self.keyCode else { return }
            let down = e.modifierFlags.rawValue & Self.rightOptionMask != 0
            let t = e.timestamp
            if down == self.isDown {
                // A press while we think the key is already down: its let-go never
                // reached us (a password field's Secure Input hides keys from
                // other apps). Count the let-go now, or the tap that should stop
                // listening is ignored and TAOS listens on and on.
                guard down else { return }
                DispatchQueue.main.async { onUp(t); onDown(t) }
                return
            }
            self.isDown = down
            DispatchQueue.main.async { down ? onDown(t) : onUp(t) }
        }
        let key: (NSEvent) -> Void = { [weak self] e in
            guard let self else { return }
            if e.keyCode == Self.escapeKeyCode { DispatchQueue.main.async { onEscape() }; return }
            guard self.isDown else { return }
            DispatchQueue.main.async { onCancel() }
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: flags) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: key) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { flags($0); return $0 }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { key($0); return $0 }) { monitors.append(m) }
    }

    deinit { monitors.forEach(NSEvent.removeMonitor) }
}

/// Types text where the cursor is: put it on the clipboard, press ⌘V, then put
/// the old clipboard back. When no text box has the cursor it doesn't press ⌘V
/// (the words would land nowhere) and leaves them on the clipboard instead.
enum Inserter {
    enum Outcome { case typed, typedSecret, noTextBox, needsPermission }

    @MainActor
    static func insert(_ text: String) async -> Outcome {
        let pb = NSPasteboard.general
        let saved: [NSPasteboardItem] = (pb.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
        pb.clearContents()
        pb.setString(text, forType: .string)
        guard AXIsProcessTrusted() else { return .needsPermission }
        // Paste even when no text box seems focused: web views and Electron apps
        // (Claude, Codex, Slack, Chrome) often hide their text boxes from Accessibility.
        // A ⌘V into nothing does no harm, and the words stay on the clipboard.
        let field = focusedElement()
        let focus = classify(field)
        let secret = focus == .secret
        let before = secret ? nil : field.flatMap(value(of:))
        let ours = pb.changeCount

        let source = CGEventSource(stateID: .combinedSessionState)
        let v: CGKeyCode = 9 // "V"
        let down = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)

        // Some apps ignore a pressed-for-you ⌘V (the ChatGPT app, 2026-12-22): when the
        // box's text can be read and it didn't change, the paste didn't land, so the
        // words stay on the clipboard for a real ⌘V.
        if let field, let before {
            try? await Task.sleep(for: .milliseconds(600))
            if value(of: field) == before { return .noTextBox }
        } else if focus == .yes || secret {
            try? await Task.sleep(for: .milliseconds(800))
        }

        // Put the old clipboard back only when we know a text box took the paste;
        // when we can't tell, the words stay on the clipboard for ⌘V.
        // A password box always gets the old clipboard back: the secret never stays on it.
        guard focus == .yes || secret else { return focus == .no ? .noTextBox : .typed }
        if pb.changeCount == ours, !saved.isEmpty || secret {
            pb.clearContents()
            if !saved.isEmpty { pb.writeObjects(saved) }
        }
        return secret ? .typedSecret : .typed
    }

    private static func value(of el: AXUIElement) -> String? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXValueAttribute as CFString, &v) == .success else { return nil }
        return v as? String
    }

    /// ⌘Z in the app in front: takes back the paste just made.
    static func undo() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let z: CGKeyCode = 6 // "Z"
        let down = CGEvent(keyboardEventSource: source, virtualKey: z, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: z, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    enum Focus { case yes, secret, no, unknown }

    /// Whether the focused element takes typing, from Accessibility. Only
    /// "no" for things that are clearly not text (a window, a button, a web page
    /// with no field selected), so an odd editor is never refused.
    static func focusedField() -> Focus { classify(focusedElement()) }

    /// The element with the keyboard focus. The system-wide question fails in some
    /// apps (ChatGPT, Codex: AXError -25204), so ask the app in front as well.
    static func focusedElement() -> AXUIElement? {
        func focused(in root: AXUIElement) -> AXUIElement? {
            var ref: CFTypeRef?
            guard AXUIElementCopyAttributeValue(root, kAXFocusedUIElementAttribute as CFString, &ref) == .success,
                  let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
            return (ref as! AXUIElement)
        }
        if let el = focused(in: AXUIElementCreateSystemWide()) { return el }
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        return focused(in: AXUIElementCreateApplication(pid))
    }

    static func classify(_ el: AXUIElement?) -> Focus {
        guard let el else { return .unknown }
        var roleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &roleRef)
        let role = roleRef as? String ?? ""
        var subroleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXSubroleAttribute as CFString, &subroleRef)
        if (subroleRef as? String) == (kAXSecureTextFieldSubrole as String) { return .secret }
        if textRoles.contains(role) { return .yes }
        var settable: DarwinBoolean = false
        if AXUIElementIsAttributeSettable(el, kAXValueAttribute as CFString, &settable) == .success,
           settable.boolValue { return .yes }
        return notTextRoles.contains(role) ? .no : .unknown
    }

    #if DEBUG
    /// Sandbox test: type by setting the focused field's selected text (no ⌘V).
    static func axInsertForTest(_ text: String) -> String {
        var ref: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(),
                                                kAXFocusedUIElementAttribute as CFString, &ref)
        guard err == .success, let ref else { return "noFocus(\(err.rawValue))" }
        let r = AXUIElementSetAttributeValue(ref as! AXUIElement, kAXSelectedTextAttribute as CFString, text as CFString)
        return "set(\(r.rawValue))"
    }
    #endif

    private static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
    private static let notTextRoles: Set<String> = [
        "AXWindow", "AXApplication", "AXWebArea", "AXButton", "AXList", "AXOutline", "AXTable", "AXRow",
        "AXCell", "AXScrollArea", "AXImage", "AXStaticText", "AXLink", "AXCheckBox", "AXRadioButton",
        "AXPopUpButton", "AXMenuButton", "AXToolbar", "AXTabGroup", "AXSplitGroup", "AXBrowser",
    ]
}

/// The last few dictations, kept on this Mac only, so a take that didn't land
/// anywhere can still be copied from the menu.
enum MacRecent {
    struct Item: Codable, Hashable { let text: String; let date: Date }
    private static let key = "taos.mac.recent"
    private static let limit = 10

    static func load() -> [Item] {
        guard let d = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Item].self, from: d)) ?? []
    }

    static func add(_ text: String) -> [Item] {
        let items = Array(([Item(text: text, date: Date())] + load()).prefix(limit))
        UserDefaults.standard.set(try? JSONEncoder().encode(items), forKey: key)
        return items
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}

/// A small pill at the bottom of the screen while listening / writing.
@MainActor
final class HUD {
    enum Look: Equatable {
        /// `output`: where the words will land ("Same" or a language). `tapped`: started by a tap.
        case listening(output: String, tapped: Bool)
        case working
        /// The words didn't go anywhere; they're on the clipboard. Hides itself.
        case notTyped
    }
    static let shared = HUD()
    private var panel: NSPanel?
    private let size = NSSize(width: 300, height: 54)

    func show(_ look: Look) {
        hideTimer?.invalidate()
        let view = NSHostingView(rootView: HUDPill(look: look, size: size))
        let panel = self.panel ?? {
            let p = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            p.level = .statusBar
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            return p
        }()
        panel.contentView = view
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.midX - size.width / 2, y: screen.minY + 60))
        }
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func hide() { hideTimer?.invalidate(); panel?.orderOut(nil) }

    /// Shows a look for a few seconds, then hides.
    func flash(_ look: Look, seconds: TimeInterval = 5) {
        show(look)
        hideTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in
            Task { @MainActor in HUD.shared.hide() }
        }
    }
    private var hideTimer: Timer?
}

private struct HUDPill: View {
    let look: HUD.Look
    let size: NSSize
    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 8) {
                switch look {
                case let .listening(output, _):
                    Circle().fill(.red).frame(width: 10, height: 10)
                    Text(L("mac.hud_listening")).font(.system(size: 13, weight: .semibold))
                    Text("→ \(output)").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                case .working:
                    ProgressView().controlSize(.small)
                    Text(L("speak.working")).font(.system(size: 13, weight: .semibold))
                case .notTyped:
                    Image(systemName: "doc.on.clipboard").foregroundStyle(.orange)
                    Text(L("mac.no_textbox")).font(.system(size: 13, weight: .semibold))
                }
            }
            if case let .listening(_, tapped) = look {
                Text(L(tapped ? "mac.hud_hint_tapped" : "mac.hud_hint_held"))
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            if look == .notTyped {
                Text(L("mac.no_textbox_hint")).font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .frame(width: size.width, height: size.height)
        .background(.regularMaterial, in: Capsule())
    }
}
