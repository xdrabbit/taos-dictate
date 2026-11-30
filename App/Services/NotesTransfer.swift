import Foundation

/// Everything the user made on this iPhone, in one JSON file, so it can move to
/// another install of TAOS (the free-team test app → the real app, a new phone).
/// Text only; no recordings exist to move.
struct NotesExport: Codable {
    var version = 1
    let exportedAt: Date
    let notebooks: [Notebook]
    let notes: [PersonalNote]
    let liveNotes: [LiveNote]
    let words: [String]
    let dialects: [String: String]
    let myLanguage: String
    let otherLanguage: String
    let style: String
}

@MainActor
enum NotesTransfer {
    private static let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]; return e
    }()
    private static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()

    /// Writes the export to a temporary file and returns it, for the share sheet.
    static func exportFile() throws -> URL {
        let day = Date().formatted(.iso8601.year().month().day())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("TAOS-notes-\(day).json")
        try exportData().write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    /// Something worth keeping: any personal or Live note (the starter notebooks alone aren't).
    static var hasNotes: Bool { !NotebookStore.shared.notes.isEmpty || !NotesStore.shared.notes.isEmpty }

    /// The export as JSON (also what the iCloud backup stores).
    static func exportData() throws -> Data {
        let export = NotesExport(
            exportedAt: Date(),
            notebooks: NotebookStore.shared.notebooks,
            notes: NotebookStore.shared.notes,
            liveNotes: NotesStore.shared.notes,
            words: SharedPrefs.words,
            dialects: SharedPrefs.dialects,
            myLanguage: SharedPrefs.myLanguage,
            otherLanguage: SharedPrefs.otherLanguage,
            style: SharedPrefs.style
        )
        return try encoder.encode(export)
    }

    struct Summary { let notebooks: Int; let notes: Int; let liveNotes: Int }

    /// Adds what is not here yet (matched by id); never overwrites or deletes.
    /// Our words are merged; languages, dialects and style are taken from the file.
    static func importFile(_ url: URL) throws -> Summary {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try importData(Data(contentsOf: url))
    }

    /// Same as importFile, from bytes (the iCloud backup).
    static func importData(_ data: Data) throws -> Summary {
        let export = try decoder.decode(NotesExport.self, from: data)
        let counts = NotebookStore.shared.merge(notebooks: export.notebooks, notes: export.notes)
        var live = 0
        for n in export.liveNotes where !NotesStore.shared.notes.contains(where: { $0.id == n.id }) {
            NotesStore.shared.save(n); live += 1
        }
        var words = SharedPrefs.words
        for w in export.words where !words.contains(where: { $0.caseInsensitiveCompare(w) == .orderedSame }) {
            words.append(w)
        }
        SharedPrefs.words = Array(words.prefix(50))
        if !export.dialects.isEmpty { SharedPrefs.dialects = export.dialects }
        SharedPrefs.myLanguage = export.myLanguage
        SharedPrefs.otherLanguage = export.otherLanguage
        SharedPrefs.style = export.style
        return Summary(notebooks: counts.notebooks, notes: counts.notes, liveNotes: live)
    }
}

extension NotebookStore {
    /// Adds notebooks and notes not already here. A notebook with the same name
    /// (the starter Personal / Work / Groceries) is joined, not duplicated.
    func merge(notebooks incoming: [Notebook], notes incomingNotes: [PersonalNote]) -> (notebooks: Int, notes: Int) {
        var mapped: [UUID: UUID] = [:]
        var addedBooks = 0
        for nb in incoming {
            if notebooks.contains(where: { $0.id == nb.id }) {
                mapped[nb.id] = nb.id
            } else if let same = notebooks.first(where: { $0.name.caseInsensitiveCompare(nb.name) == .orderedSame }) {
                mapped[nb.id] = same.id
            } else {
                mapped[nb.id] = restore(nb).id
                addedBooks += 1
            }
        }
        var addedNotes = 0
        for n in incomingNotes where note(n.id) == nil {
            guard let book = mapped[n.notebookID] ?? notebooks.first?.id else { continue }
            var copy = n
            copy.notebookID = book
            restore(copy)
            addedNotes += 1
        }
        return (addedBooks, addedNotes)
    }
}
