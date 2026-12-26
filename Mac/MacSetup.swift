import AppKit
import AVFoundation
import Combine
import SwiftUI

/// Setup by the hand on the Mac: sign in, the microphone, permission to type, then a try.
/// One thing at a time, and each step moves on by itself once it's done. Opens at launch
/// while anything is missing, and from the menu or Settings any time.
@MainActor
final class MacSetup: NSObject, ObservableObject, NSWindowDelegate {
    enum Step: Int { case signIn = 1, mic, typing, tryIt, done }
    static let shared = MacSetup()

    @Published private(set) var step: Step = .signIn
    @Published private(set) var micDenied = false
    /// System Settings is open for the drag, and this window sits beside it.
    @Published private(set) var dragging = false

    private var auth: AuthManager!
    private var talk: HoldToTalk!
    private var window: NSPanel?
    private var openedAt = Date()
    private var timer: Timer?
    private var launch: AnyCancellable?

    /// Called once, as TAOS starts.
    func start(auth: AuthManager, talk: HoldToTalk) {
        self.auth = auth
        self.talk = talk
        launch = auth.$state.first { $0 != .loading }.receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self, self.somethingMissing else { return }
            self.show()
        }
    }

    var somethingMissing: Bool {
        #if DEBUG
        if UserDefaults.standard.integer(forKey: "setupStep") > 0 { return true }
        #endif
        return next() != .tryIt
    }

    func show() {
        if window == nil {
            let w = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = L("mac.setup.window")
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.level = .floating            // stays above System Settings, where the drag goes
            w.hidesOnDeactivate = false
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.contentViewController = NSHostingController(rootView: MacSetupView(setup: self, auth: auth, talk: talk))
            window = w
        }
        openedAt = Date()
        dragging = false
        step = next()
        front()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func close() { window?.close() }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        dragging = false
    }

    /// The first thing still missing.
    private func next() -> Step {
        #if DEBUG
        if let forced = Step(rawValue: UserDefaults.standard.integer(forKey: "setupStep")) { return forced }
        // Check the later steps in a test copy that isn't signed in.
        let skipSignIn = ProcessInfo.processInfo.arguments.contains("-setupPreview")
        #else
        let skipSignIn = false
        #endif
        if !skipSignIn { guard case .signedIn = auth.state else { return .signIn } }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return .mic }
        return AXIsProcessTrusted() ? .tryIt : .typing
    }

    private func tick() {
        let mic = AVCaptureDevice.authorizationStatus(for: .audio)
        micDenied = mic == .denied || mic == .restricted
        guard step != .done else { return }
        var now = next()
        if now == .tryIt, let last = talk.recent.first, last.date > openedAt { now = .done }
        if now != step {
            let wasAway = dragging || step == .mic
            step = now
            dragging = false
            if wasAway { front() }         // back from System Settings: come to them
        } else if dragging {
            dock()
        }
    }

    private func front() {
        NSApp.activate(ignoringOtherApps: true)
        // Its size follows the step, so settle that before centering.
        if let window, let view = window.contentViewController?.view {
            view.layoutSubtreeIfNeeded()
            window.setContentSize(view.fittingSize)
            window.center()
            window.makeKeyAndOrderFront(nil)
        }
    }

    // MARK: What the buttons do

    func askMic() {
        if micDenied { open("Privacy_Microphone"); return }
        Task { _ = await MacRecorder.permission(); tick() }
    }

    func openAccessibility() {
        dragging = true
        open("Privacy_Accessibility")
    }

    private func open(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
    }

    /// Beside the System Settings window, so the icon and the list are both in view.
    private func dock() {
        guard let window, NSEvent.pressedMouseButtons == 0,
              let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let info = list.first(where: { $0[kCGWindowOwnerPID as String] as? pid_t == pid && $0[kCGWindowLayer as String] as? Int == 0 }),
              let dict = info[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: dict),
              let main = NSScreen.screens.first else { return }
        // Window list: from the top of the main screen, down. AppKit: from its bottom, up.
        let settings = CGRect(x: r.minX, y: main.frame.maxY - r.maxY, width: r.width, height: r.height)
        window.setFrameOrigin(Self.place(window.frame.size, beside: settings,
                                         in: (NSScreen.screens.first { $0.frame.intersects(settings) } ?? main).visibleFrame))
    }

    /// Right of it if there's room, else left, else over its bottom left (the sidebar, not the list).
    nonisolated static func place(_ size: CGSize, beside s: CGRect, in screen: CGRect) -> CGPoint {
        let gap: CGFloat = 12
        let y = min(max(s.maxY - size.height, screen.minY), screen.maxY - size.height)
        if s.maxX + gap + size.width <= screen.maxX { return CGPoint(x: s.maxX + gap, y: y) }
        if s.minX - gap - size.width >= screen.minX { return CGPoint(x: s.minX - gap - size.width, y: y) }
        return CGPoint(x: max(s.minX - size.width / 2, screen.minX), y: max(s.minY, screen.minY))
    }
}

private struct MacSetupView: View {
    @ObservedObject var setup: MacSetup
    @ObservedObject var auth: AuthManager
    @ObservedObject var talk: HoldToTalk
    @State private var text = ""
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 14) {
            if setup.step != .done {
                Text(String(format: L("mac.setup.count"), setup.step.rawValue, 4)).font(.caption).foregroundStyle(.secondary)
            }
            switch setup.step {
            case .signIn:
                MacSignInView(auth: auth)
            case .mic:
                badge("mic.fill")
                words("mac.setup.mic", setup.micDenied ? "mac.setup.mic_denied" : "mac.setup.mic_body")
                main(setup.micDenied ? "mac.setup.open_settings" : "mac.setup.continue") { setup.askMic() }
            case .typing:
                if setup.dragging {
                    words("mac.setup.drag", "mac.setup.drag_body")
                    AppIconDrag().frame(width: 96, height: 96)
                        .accessibilityLabel("TAOS Dictate")
                    Image(systemName: "hand.draw.fill").font(.title2).foregroundStyle(MacSetup.accent)
                    note("mac.setup.drag_listed")
                    Button(L("mac.setup.open_again")) { setup.openAccessibility() }.buttonStyle(.link)
                } else {
                    badge("keyboard")
                    words("mac.setup.typing", "mac.setup.typing_body")
                    main("mac.setup.open_settings") { setup.openAccessibility() }
                }
            case .tryIt:
                words("mac.setup.try", "mac.setup.try_body")
                TextEditor(text: $text)
                    .font(.title3).focused($typing).frame(height: 84)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
                    .onAppear { typing = true }
                Text(talk.phase == .idle ? (talk.message ?? " ") : talk.statusLine).font(.callout).foregroundStyle(.secondary)
            case .done:
                badge("checkmark")
                words("mac.setup.done", "mac.setup.done_body")
                if let last = talk.recent.first { Text("“\(last.text)”").italic().lineLimit(3).multilineTextAlignment(.center) }
                main("mac.setup.finish") { setup.close() }
            }
        }
        .padding(.horizontal, 28).padding(.top, 34).padding(.bottom, 26)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func badge(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 34, weight: .bold)).foregroundStyle(.white)
            .frame(width: 80, height: 80).background(MacSetup.accent, in: Circle()).accessibilityHidden(true)
    }
    @ViewBuilder private func words(_ title: String, _ body: String) -> some View {
        Text(L(title)).font(.title2.bold()).multilineTextAlignment(.center)
        Text(L(body)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }
    private func note(_ key: String) -> some View {
        Text(L(key)).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }
    private func main(_ key: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(L(key)).font(.headline).foregroundStyle(.white)
                .padding(.horizontal, 22).padding(.vertical, 9)
                .background(MacSetup.accent, in: Capsule())   // orange even when another window is active
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
    }
}

extension MacSetup {
    static let accent = Color(red: 0.86, green: 0.38, blue: 0.20)
}

/// The TAOS icon as the app file itself: dropped on the Accessibility list, macOS adds TAOS.
private struct AppIconDrag: NSViewRepresentable {
    func makeNSView(context: Context) -> IconView { IconView() }
    func updateNSView(_ v: IconView, context: Context) {}

    final class IconView: NSImageView, NSDraggingSource {
        init() {
            super.init(frame: .zero)
            image = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
            imageScaling = .scaleProportionallyUpOrDown
            unregisterDraggedTypes()
        }
        required init?(coder: NSCoder) { fatalError() }

        // System Settings is the active app here: the first press must already start the drag.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDown(with event: NSEvent) {}
        override func mouseDragged(with event: NSEvent) {
            let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
            item.setDraggingFrame(bounds, contents: image)
            beginDraggingSession(with: [item], event: event, source: self)
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .outsideApplication ? [.copy, .link, .generic] : []
        }
    }
}
