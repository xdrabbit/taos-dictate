import SwiftUI
import AppKit

// TAOS for the Mac: a menu bar app. Hold Right Option and talk (or tap it, talk,
// tap again) — the text is typed into whatever has the cursor. All speech work happens on the TAOS
// backend (same /api/dictate as the phone); this app records and pastes.

@main
struct TaosMacApp: App {
    @StateObject private var auth: AuthManager
    @StateObject private var talk: HoldToTalk

    init() {
        let auth = AuthManager()
        _auth = StateObject(wrappedValue: auth)
        // Made only when SwiftUI first asks for it, once the app is up. Its key monitors must not
        // be installed from this init, before the app exists: the menu then ignored clicks.
        _talk = StateObject(wrappedValue: Self.makeTalk(auth))
    }

    private static func makeTalk(_ auth: AuthManager) -> HoldToTalk {
        let talk = HoldToTalk(auth: auth)
        MacSetup.shared.start(auth: auth, talk: talk)
        return talk
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContent(talk: talk, auth: auth)
        } label: {
            Image(systemName: talk.menuSymbol)
        }

        Window(L("mac.signin_title"), id: "signin") {
            MacSignInView(auth: auth)
        }
        .windowResizability(.contentSize)

        Settings {
            MacSettingsView()
        }
    }
}

/// The menu under the menu bar icon.
struct MenuContent: View {
    @ObservedObject var talk: HoldToTalk
    @ObservedObject var auth: AuthManager
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var style = SharedPrefs.style

    var body: some View {
        Text(talk.statusLine)
        if let message = talk.message { Text(message) }

        if !talk.trusted {
            Button(L("mac.setup.menu")) { MacSetup.shared.show() }
        }

        if talk.isListening {
            Button(L("mac.stop_type")) { talk.stopFromMenu() }
            Button(L("mac.cancel_listening")) { talk.cancelFromMenu() }
        }
        if let last = talk.last, !talk.isListening {
            Button(String(format: L("mac.redo_in"), last.flippedLabel)) { talk.redoLast() }
        }

        Menu(L("mac.recent")) {
            if talk.recent.isEmpty { Text(L("mac.recent_empty")) }
            ForEach(talk.recent, id: \.self) { item in
                Button(Self.preview(item.text)) { talk.copyRecent(item) }
            }
            if !talk.recent.isEmpty {
                Divider()
                Button(L("mac.recent_clear")) { talk.clearRecent() }
            }
        }

        Divider()

        Picker(L("mac.style"), selection: $style) {
            ForEach(DictateStyle.allCases) { Text($0.label).tag($0.rawValue) }
        }
        .onChange(of: style) { _, v in SharedPrefs.style = v }

        Picker(L("speak.output"), selection: Binding(
            get: { talk.target ?? "" },
            set: { talk.target = $0.isEmpty ? nil : $0 }
        )) {
            Text(L("speak.same")).tag("")
            ForEach(Language.all) { Text($0.label).tag($0.code) }
        }

        if talk.perAppCount > 0 {
            Button(String(format: L("mac.forget_apps"), talk.perAppCount)) { talk.forgetPerAppLanguages() }
        }

        // Not SettingsLink: a menu bar app isn't the active app, so its window opened behind the others.
        Button(L("mac.settings")) {
            NSApp.activate(ignoringOtherApps: true)
            openSettings()
        }
        .keyboardShortcut(",")

        Divider()

        switch auth.state {
        case let .signedIn(email):
            Text(email)
            Button(L("settings.sign_out")) { Task { await auth.signOut() } }
        case .signedOut:
            Button(L("mac.sign_in")) {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "signin")
            }
        case .loading:
            EmptyView()
        }

        Divider()
        Button(L("mac.quit")) { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    /// One line of a dictation for the Recent menu.
    static func preview(_ text: String) -> String {
        let line = text.replacingOccurrences(of: "\n", with: " ")
        return line.count > 60 ? String(line.prefix(60)) + "…" : line
    }
}
