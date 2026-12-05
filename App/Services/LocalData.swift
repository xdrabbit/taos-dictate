import Foundation

/// Everything TAOS keeps on this iPhone, erased after the account is deleted
/// (App Review 5.1.1(v); the server side is POST /api/account/delete).
/// Only called once the server has confirmed: a failed deletion leaves the phone
/// exactly as it was.
@MainActor
enum LocalData {
    static func eraseAll() {
        NotebookStore.shared.eraseAll()
        NotesStore.shared.eraseAll()
        NotesBackup.erase()
        let fm = FileManager.default

        // Preferences: the app's own, then the App Group's (keyboard, words, consent).
        if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
        let group = TaosConfig.appGroup
        if let shared = UserDefaults(suiteName: group) {
            shared.removePersistentDomain(forName: group)
            for key in shared.dictionaryRepresentation().keys where key.hasPrefix("taos.") {
                shared.removeObject(forKey: key)
            }
        }

        // Files shared with the keyboard (pending dictation, keyboard session).
        // Library/ holds the preferences system's own files; leave it to the system.
        if let root = fm.containerURL(forSecurityApplicationGroupIdentifier: group) {
            for item in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            where item.lastPathComponent != "Library" {
                try? fm.removeItem(at: item)
            }
        }

        // Anything left in Application Support, and temporary recordings.
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        for item in (try? fm.contentsOfDirectory(at: support, includingPropertiesForKeys: nil)) ?? [] {
            try? fm.removeItem(at: item)
        }
        for item in (try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil)) ?? [] {
            try? fm.removeItem(at: item)
        }
    }
}

extension AuthManager {
    /// Delete the account on TAOS, then erase this iPhone's copy and sign out.
    /// Throws (and touches nothing here) if the server didn't confirm.
    /// iPhone app only: the keyboard and the Mac app compile AuthManager too.
    func deleteAccount() async throws {
        try await DictateAPI(tokens: tokenProvider).deleteAccount()
        LocalData.eraseAll()
        await signOut()
    }
}
