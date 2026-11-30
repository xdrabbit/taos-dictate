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
            guard down != self.isDown else { return }
            self.isDown = down
            let t = e.timestamp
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
/// the old clipboard back. Returns false (text left on the clipboard) without
/// Accessibility permission.
enum Inserter {
    @MainActor
    static func insert(_ text: String) -> Bool {
        let pb = NSPasteboard.general
        let saved: [NSPasteboardItem] = (pb.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
        pb.clearContents()
        pb.setString(text, forType: .string)
        guard AXIsProcessTrusted() else { return false }
        let ours = pb.changeCount

        let source = CGEventSource(stateID: .combinedSessionState)
        let v: CGKeyCode = 9 // "V"
        let down = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)

        // Give the app time to read the clipboard, then restore what was there
        // (unless something else has written to it since).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard pb.changeCount == ours, !saved.isEmpty else { return }
            pb.clearContents()
            pb.writeObjects(saved)
        }
        return true
    }
}

/// A small pill at the bottom of the screen while listening / writing.
@MainActor
final class HUD {
    enum Look: Equatable {
        /// `output`: where the words will land ("Same" or a language). `tapped`: started by a tap.
        case listening(output: String, tapped: Bool)
        case working
    }
    static let shared = HUD()
    private var panel: NSPanel?
    private let size = NSSize(width: 300, height: 54)

    func show(_ look: Look) {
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

    func hide() { panel?.orderOut(nil) }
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
                }
            }
            if case let .listening(_, tapped) = look {
                Text(L(tapped ? "mac.hud_hint_tapped" : "mac.hud_hint_held"))
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .frame(width: size.width, height: size.height)
        .background(.regularMaterial, in: Capsule())
    }
}
