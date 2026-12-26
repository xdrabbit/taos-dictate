import AVFAudio
import SwiftUI

@main
struct TaosDictateApp: App {
    @StateObject private var auth = AuthManager()
    @Environment(\.scenePhase) private var scenePhase

    /// Mirrors SharedPrefs.aiConsent (App Group), so the screen updates when it's given.

    @State private var consented = SharedPrefs.aiConsent
    @State private var settingUp = SetupGuideView.needed

    #if DEBUG
    init() {
        // -setupPreview: the guided setup from its first screen, whatever this Simulator has done before.
        if ProcessInfo.processInfo.arguments.contains("-setupPreview") {
            UserDefaults.standard.removeObject(forKey: SetupGuideView.stepKey)
            UserDefaults.standard.removeObject(forKey: "taos.setup.away")
            _settingUp = State(initialValue: true)
        }
    }
    #endif


    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                // Layout check in the Simulator without signing in: launch with -uiPreview.
                let preview = ProcessInfo.processInfo.arguments.contains("-uiPreview")
                #else
                let preview = false
                #endif
                if ProcessInfo.processInfo.arguments.contains("-consentPreview") {
                    #if DEBUG
                    ConsentView {}
                    #endif
                } else if ProcessInfo.processInfo.arguments.contains("-setupPreview") {
                    #if DEBUG
                    if settingUp { SetupGuideView { settingUp = false } } else { RootView(auth: auth) }
                    #endif
                } else if ProcessInfo.processInfo.arguments.contains("-kbPreview") {
                    #if DEBUG
                    KeyboardPreview().ignoresSafeArea(edges: .bottom).background(Color(white: 0.82))
                    #endif
                } else if preview { RootView(auth: auth) } else {
                switch auth.state {
                case .loading:
                    ProgressView()
                case .signedOut:
                    SignInView()
                case .signedIn:
                    if consented, settingUp { SetupGuideView { settingUp = false } }
                    else if consented { RootView(auth: auth) } else {
                        ConsentView { SharedPrefs.aiConsent = true; consented = true }
                    }
                }
                }
            }
            .environmentObject(auth)
            .task { NotesBackup.restoreIfFresh() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { NotesBackup.save() }
                // Also on the way out: permission may have been given while TAOS was open.
                if phase != .inactive { SharedPrefs.micGranted = AVAudioApplication.shared.recordPermission == .granted }
            }
            .tint(Color.taosAccent)
            // The TAOS keyboard's mic opens taosdictate://session. Handled here, not in
            // RootView, so a cold launch (still restoring sign-in) isn't lost.
            .onOpenURL { url in
                if url.host == "session" {
                    let decode = url.query?.contains("decode") == true
                    KeyboardSession.shared.handleOpenFromKeyboard(decode: decode)
                }
            }
        }
    }
}

extension Color {
    static let taosAccent = Color(red: 0.86, green: 0.38, blue: 0.20)
}

/// The record button stays TAOS orange; while recording it breathes an orange glow.
struct RecordingGlow: ViewModifier {
    let on: Bool
    @State private var bright = false

    func body(content: Content) -> some View {
        content
            .shadow(color: Color.taosAccent.opacity(on ? (bright ? 0.9 : 0.35) : 0), radius: bright ? 34 : 14)
            .onAppear(perform: update)
            .onChange(of: on) { _, _ in update() }
    }

    private func update() {
        if on {
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { bright = true }
        } else {
            withAnimation(.easeOut(duration: 0.3)) { bright = false }
        }
    }
}
