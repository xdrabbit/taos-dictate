import Foundation

/// A copy of everything in "Your notes" (the same JSON as Export) in the user's own
/// private iCloud Drive container, so deleting TAOS can't wipe their notes.
///   - saved whenever TAOS goes to the background, if there is anything to keep;
///   - restored automatically on a fresh install (no notes here yet), merged by id
///     like Import, so nothing is ever overwritten.
/// No iCloud account, or iCloud Drive off: nothing happens and the app works as before.
@MainActor
enum NotesBackup {
    private static let fileName = "TAOS-notes-backup.json"
    private static let lastKey = "taos.backup.last"

    /// When the last backup was written (shown in Settings).
    static var lastBackup: Date? { UserDefaults.standard.object(forKey: lastKey) as? Date }

    /// The container's Documents folder; nil without iCloud. Slow the first time: call off main.
    nonisolated private static func fileURL() -> URL? {
        guard let root = FileManager.default.url(forUbiquityContainerIdentifier: nil) else { return nil }
        let docs = root.appendingPathComponent("Documents", isDirectory: true)
        try? FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        return docs.appendingPathComponent(fileName)
    }

    /// Account deleted (LocalData): remove the backup from the user's iCloud Drive too.
    static func erase() {
        UserDefaults.standard.removeObject(forKey: lastKey)
        Task.detached(priority: .utility) {
            guard let url = fileURL() else { return }
            var error: NSError?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &error) { u in
                try? FileManager.default.removeItem(at: u)
            }
        }
    }

    static func save() {
        guard NotesTransfer.hasNotes, let data = try? NotesTransfer.exportData() else { return }
        Task.detached(priority: .utility) {
            guard let url = fileURL() else { return }
            var error: NSError?
            var ok = false
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &error) { u in
                ok = (try? data.write(to: u, options: .atomic)) != nil
            }
            if ok { await MainActor.run { UserDefaults.standard.set(Date(), forKey: lastKey) } }
        }
    }

    /// Fresh install: bring the notes back. Tries for about a minute, because iCloud may
    /// not have downloaded the file yet right after install.
    static func restoreIfFresh() {
        guard !NotesTransfer.hasNotes else { return }
        Task {
            for _ in 0..<12 {
                if let s = await restore() {
                    print("[taos-backup] restored \(s.notes) notes, \(s.liveNotes) live notes")
                    return
                }
                if NotesTransfer.hasNotes { return } // the user started fresh meanwhile
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// Settings › Restore: merge the backup in. nil when there is no backup to read.
    @discardableResult
    static func restore() async -> NotesTransfer.Summary? {
        let data: Data? = await Task.detached(priority: .userInitiated) {
            guard let url = fileURL() else { return nil }
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            var error: NSError?
            var read: Data?
            // A coordinated read waits for iCloud to download the file if it's known.
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { u in
                read = try? Data(contentsOf: u)
            }
            return read
        }.value
        guard let data else { return nil }
        return try? NotesTransfer.importData(data)
    }
}
