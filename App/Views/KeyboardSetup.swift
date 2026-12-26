import SwiftUI

/// Settings › TAOS keyboard: what's set up and what isn't, each with a check.
/// Apple lets no app turn its own keyboard or Full Access on, so the best we can do is
/// open Settings at TAOS's page (Keyboards is right there) and check when they come back.
struct KeyboardSetupSection: View {
    @Environment(\.scenePhase) private var phase
    @State private var ready = SharedPrefs.keyboardReady != nil
    @State private var mic = SharedPrefs.micGranted
    @State private var silent = SharedPrefs.keyboardSilent
    @State private var guiding = false

    var body: some View {
        Section {
            Button { guiding = true } label: { Label(L("setup.guide"), systemImage: "hand.point.right") }
                .accessibilityIdentifier("setup.guide")
                .fullScreenCover(isPresented: $guiding, onDismiss: reload) { SetupGuideView { guiding = false } }
            step(L("kbsetup.mic"), done: mic)
            step(L("kbsetup.added"), done: ready, help: ready ? nil : L("kbsetup.added_help"))
            if silent {
                Label(L("kbsetup.silent"), systemImage: "mic.slash")
                    .font(.footnote).foregroundStyle(.orange)
            }
            Button(L("settings.open_settings")) {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
        } header: { Text(L("settings.keyboard")) } footer: { Text(L("settings.keyboard_help")) }
        .onChange(of: phase) { _, p in if p == .active { reload() } }
        .onAppear { reload() }
    }

    private func reload() {
        ready = SharedPrefs.keyboardReady != nil
        mic = SharedPrefs.micGranted
        silent = SharedPrefs.keyboardSilent
    }

    private func step(_ title: String, done: Bool, help: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(done ? .green : .secondary)
            }
            if let help { Text(help).font(.footnote).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(done ? L("kbsetup.done") : L("kbsetup.not_done"))
    }
}
