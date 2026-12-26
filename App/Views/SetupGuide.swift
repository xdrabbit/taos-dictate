import AVFAudio
import SwiftUI

/// Setup by the hand, one thing per screen: the microphone, then (only if they want it) the
/// keyboard. Shown once after the consent screen, and from Settings › TAOS keyboard.
/// Apple lets no app turn its own keyboard on, so this opens Settings, shows what to tap,
/// remembers where they were, and ends with a practice message that proves it works.
struct SetupGuideView: View {
    enum Step: String, CaseIterable { case mic, choice, settings, practice, done }

    static let stepKey = "taos.setup.step"
    static let seenKey = "taos.setup.seen"
    /// New here, and no keyboard yet.
    static var needed: Bool { !UserDefaults.standard.bool(forKey: seenKey) && SharedPrefs.keyboardReady == nil }

    let onFinish: () -> Void
    @Environment(\.scenePhase) private var phase
    /// Kept: iOS can close TAOS while they're away in Settings.
    @AppStorage(SetupGuideView.stepKey) private var saved = Step.mic.rawValue
    @State private var micDenied = AVAudioApplication.shared.recordPermission == .denied
    /// Kept too: closed by iOS while away, TAOS still picks up at the practice step.
    @AppStorage("taos.setup.away") private var openedSettings = false
    @State private var practiceStart = Date()
    @State private var keyboardUp = false
    @State private var text = ""
    @FocusState private var typing: Bool

    private var step: Step { Step(rawValue: saved) ?? .mic }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ScrollView {
                VStack(spacing: 20) { content }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 16)
                    .readableWidth()
            }
            .scrollBounceBehavior(.basedOnSize)
            VStack(spacing: 14) { buttons }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .readableWidth()
        }
        .background(Color(.systemBackground))
        .onAppear {
            refreshMic()
            if step == .settings, openedSettings { openedSettings = false; go(.practice) }
        }
        .onChange(of: phase) { _, p in
            guard p == .active else { return }
            refreshMic()
            // Back from Settings: straight on to trying it.
            if step == .settings, openedSettings { openedSettings = false; go(.practice) }
        }
    }

    private var topBar: some View {
        HStack {
            if step == .settings || step == .practice {
                Button { go(step == .practice ? .settings : .choice) } label: { Label(L("setup.back"), systemImage: "chevron.left") }
            }
            Spacer()
            if step != .done { Button(L("setup.skip")) { finish() }.accessibilityIdentifier("setup.skip") }
        }
        .padding(.horizontal, 24)
        .frame(height: 44)
    }

    // MARK: Screens

    @ViewBuilder private var content: some View {
        switch step {
        case .mic:
            badge("mic.fill")
            words("setup.mic.title", micDenied ? "setup.mic.denied" : "setup.mic.body")
        case .choice:
            badge("keyboard")
            words("setup.choice.title", "setup.choice.body")
        case .settings:
            words("setup.settings.title", "setup.settings.body")
            VStack(alignment: .leading, spacing: 14) {
                numbered(1, "setup.settings.1") { row { Label(L("setup.pic.keyboards"), systemImage: "keyboard"); Spacer(); Image(systemName: "chevron.right").foregroundStyle(.tertiary) } }
                numbered(2, "setup.settings.2") { row { Text("TAOS"); Spacer(); SwitchPicture() } }
                numbered(3, "setup.settings.3") { row { Text(L("setup.pic.full_access")); Spacer(); SwitchPicture() } }
            }
            // iOS sometimes opens Settings at its main list instead of TAOS's page.
            Label(L("setup.settings.lost"), systemImage: "lightbulb.fill")
                .font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                .padding(14).background(Color.taosAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
            note("setup.settings.why")
        case .practice:
            words("setup.practice.title", keyboardUp ? "setup.practice.talk" : "setup.practice.switch")
            if keyboardUp {
                Label(L("setup.practice.on"), systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(.green)
            } else {
                GlobePicture()
            }
            TextField(L("setup.practice.placeholder"), text: $text, axis: .vertical)
                .lineLimit(1...4)
                .focused($typing)
                .padding(14)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
                .accessibilityIdentifier("setup.field")
                .task { await watchKeyboard() }
            if !keyboardUp { note("setup.practice.missing") }
        case .done:
            badge("checkmark")
            words("setup.done.title", SharedPrefs.keyboardReady == nil ? "setup.done.app" : "setup.done.keyboard")
        }
    }

    @ViewBuilder private var buttons: some View {
        switch step {
        case .mic:
            if micDenied { primary("settings.open_settings", action: openSettings) } else { primary("setup.mic.allow", action: askMic) }
        case .choice:
            primary("setup.choice.yes") { go(.settings) }
            Button(L("setup.choice.no")) { go(.done) }.font(.headline).accessibilityIdentifier("setup.no")
        case .settings:
            primary("settings.open_settings") { openedSettings = true; openSettings() }
            Button(L("setup.settings.already")) { go(.practice) }.accessibilityIdentifier("setup.already")
        case .practice:
            if keyboardUp && !text.isEmpty { primary("setup.practice.worked") { go(.done) } }
        case .done:
            primary("setup.done.start", action: finish)
        }
    }

    // MARK: Pieces

    private func badge(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 52, weight: .bold)).foregroundStyle(.white)
            .frame(width: 128, height: 128)
            .background(Color.taosAccent, in: Circle())
            .padding(.top, 36).padding(.bottom, 8)
            .accessibilityHidden(true)
    }

    @ViewBuilder private func words(_ title: String, _ body: String) -> some View {
        Text(L(title)).font(.title.bold()).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
        Text(L(body)).font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
    }

    private func note(_ key: String) -> some View {
        Text(L(key)).font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func numbered<P: View>(_ n: Int, _ key: String, @ViewBuilder picture: () -> P) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.headline).foregroundStyle(.white).frame(width: 28, height: 28).background(Color.taosAccent, in: Circle())
            VStack(alignment: .leading, spacing: 8) {
                Text(L(key)).font(.headline)
                picture().accessibilityHidden(true)
            }
        }
    }

    /// A row drawn like the ones in iPhone Settings.
    private func row<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        HStack { c() }
            .padding(.horizontal, 14).frame(minHeight: 46)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private func primary(_ key: String, action: @escaping () -> Void) -> some View {
        Button(L(key), action: action).buttonStyle(BigButton()).accessibilityIdentifier("setup.next")
    }

    // MARK: Actions

    private func go(_ s: Step) {
        typing = false
        if s == .practice { keyboardUp = false; text = ""; practiceStart = Date() }
        withAnimation { saved = s.rawValue }
    }

    private func askMic() {
        Task {
            let ok = await AVAudioApplication.requestRecordPermission()
            SharedPrefs.micGranted = ok
            if ok { go(.choice) } else { micDenied = true }
        }
    }

    /// Allowed already, or just now in Settings: nothing to ask.
    private func refreshMic() {
        let p = AVAudioApplication.shared.recordPermission
        SharedPrefs.micGranted = p == .granted
        micDenied = p == .denied
        if step == .mic, p == .granted { go(.choice) }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

    /// The TAOS keyboard stamps the App Group each time it comes up with Full Access.
    private func watchKeyboard() async {
        try? await Task.sleep(for: .milliseconds(500))
        typing = true
        while !Task.isCancelled {
            if let t = SharedPrefs.keyboardReady, t >= practiceStart, !keyboardUp { withAnimation { keyboardUp = true } }
            try? await Task.sleep(for: .milliseconds(400))
        }
    }

    private func finish() {
        typing = false
        UserDefaults.standard.set(true, forKey: Self.seenKey)
        saved = Step.mic.rawValue
        openedSettings = false
        onFinish()
    }
}

/// A Settings switch turning itself on, again and again.
private struct SwitchPicture: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var on = false

    var body: some View {
        Capsule().fill(on || still ? Color.green : Color(.systemGray4))
            .frame(width: 50, height: 30)
            .overlay(alignment: on || still ? .trailing : .leading) { Circle().fill(.white).padding(2) }
            .task {
                while !still, !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(on ? 2 : 0.9))
                    withAnimation(.snappy) { on.toggle() }
                }
            }
    }
}

/// Hold the globe, slide to TAOS.
private struct GlobePicture: View {
    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            Image(systemName: "globe").font(.title).foregroundStyle(.white)
                .frame(width: 52, height: 52).background(Color.taosAccent, in: Circle())
            Image(systemName: "arrow.right").font(.headline).foregroundStyle(.secondary).frame(height: 52)
            VStack(alignment: .leading, spacing: 0) {
                Text("English (US)").foregroundStyle(.secondary).padding(.horizontal, 12).padding(.vertical, 7)
                Text("TAOS").bold().foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading).background(Color.taosAccent)
            }
            .fixedSize()
            .background(Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .accessibilityHidden(true)
    }
}
