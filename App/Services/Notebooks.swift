import Foundation
import UIKit

/// A named notebook: Groceries, Work, Personal… Each has the format its new
/// notes come out in (a grocery list as a list).
struct Notebook: Codable, Identifiable, Equatable, Hashable {
    let id: UUID
    var name: String
    var format: DictateFormat
    var symbol: String
    let createdAt: Date
}

/// A personal note. Text only: the recording is never kept.
struct PersonalNote: Codable, Identifiable, Equatable, Hashable {
    let id: UUID
    var notebookID: UUID
    let createdAt: Date
    var updatedAt: Date
    var body: String
    var format: DictateFormat

    /// The first meaningful line, without its Markdown, list or email prefix.
    var title: String {
        let first = body.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        var t = first.trimmingCharacters(in: .whitespaces)
        for prefix in ["Subject:", "Asunto:", "#", "- [x]", "- [ ]", "-", "•"] where t.hasPrefix(prefix) {
            t = String(t.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        return t.isEmpty ? L("notebook.untitled") : String(t.prefix(80))
    }

    var preview: String {
        body.split(separator: "\n", omittingEmptySubsequences: true).dropFirst().prefix(2)
            .map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " · ")
    }

    func matches(_ q: String) -> Bool { q.isEmpty || body.localizedCaseInsensitiveContains(q) }
}

/// Checklist lines: "- item" (open), "- [x] item" (done). The server writes
/// lists as "- " lines (contract "Format"); the check mark is added here.
enum Checklist {
    struct Item: Identifiable { let id: Int; let text: String; let done: Bool }

    /// The note as it should sound: list dashes, checkboxes and Markdown marks dropped.
    static func spoken(_ body: String) -> String {
        body.components(separatedBy: "\n").map { line in
            var t = line.trimmingCharacters(in: .whitespaces)
            for prefix in ["- [x] ", "- [X] ", "- [ ] ", "- ", "* ", "• "] where t.hasPrefix(prefix) {
                t.removeFirst(prefix.count); break
            }
            while t.hasPrefix("#") { t.removeFirst() }
            return t.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
        }
        .filter { !$0.isEmpty }
        .joined(separator: "\n")
    }

    static func items(_ body: String) -> [Item]? {
        let lines = body.components(separatedBy: "\n")
        var out: [Item] = []
        for (i, raw) in lines.enumerated() {
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.isEmpty { continue }
            if l.hasPrefix("- [x] ") || l.hasPrefix("- [X] ") { out.append(Item(id: i, text: String(l.dropFirst(6)), done: true)) }
            else if l.hasPrefix("- [ ] ") { out.append(Item(id: i, text: String(l.dropFirst(6)), done: false)) }
            else if l.hasPrefix("- ") { out.append(Item(id: i, text: String(l.dropFirst(2)), done: false)) }
            else { return nil }   // not a pure list: show it as text
        }
        return out.isEmpty ? nil : out
    }

    static func toggle(_ body: String, line: Int) -> String {
        var lines = body.components(separatedBy: "\n")
        guard lines.indices.contains(line), let item = items(lines[line]).flatMap(\.first) else { return body }
        lines[line] = (item.done ? "- " : "- [x] ") + item.text
        return lines.joined(separator: "\n")
    }

    /// Removes the ticked items.
    static func clearDone(_ body: String) -> String {
        body.components(separatedBy: "\n").filter { l in
            let t = l.trimmingCharacters(in: .whitespaces)
            return !(t.hasPrefix("- [x] ") || t.hasPrefix("- [X] "))
        }.joined(separator: "\n")
    }
}

/// Notebooks and personal notes, in Application Support/Notebooks (file
/// protection on, never in the App Group). Live notes stay in NotesStore and
/// show up as the built-in "Live" notebook.
@MainActor
final class NotebookStore: ObservableObject {
    static let shared = NotebookStore()

    @Published private(set) var notebooks: [Notebook] = []
    @Published private(set) var notes: [PersonalNote] = []

    private let dir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("Notebooks", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    private var notebooksFile: URL { dir.appendingPathComponent("notebooks.json") }
    private var notesFile: URL { dir.appendingPathComponent("notes.json") }

    private init() {
        notebooks = (try? Self.decoder.decode([Notebook].self, from: Data(contentsOf: notebooksFile))) ?? []
        notes = (try? Self.decoder.decode([PersonalNote].self, from: Data(contentsOf: notesFile))) ?? []
        seedIfEmpty()
    }

    /// Account deleted (LocalData): every note and notebook gone, back to the starters.
    func eraseAll() {
        try? FileManager.default.removeItem(at: notebooksFile)
        try? FileManager.default.removeItem(at: notesFile)
        notes = []
        notebooks = []
        seedIfEmpty()
    }

    private func seedIfEmpty() {
        if notebooks.isEmpty {
            let now = Date()
            notebooks = [
                Notebook(id: UUID(), name: L("notebook.seed_personal"), format: .text, symbol: "person", createdAt: now),
                Notebook(id: UUID(), name: L("notebook.seed_work"), format: .bullets, symbol: "briefcase", createdAt: now),
                Notebook(id: UUID(), name: L("notebook.seed_groceries"), format: .list, symbol: "cart", createdAt: now),
            ]
            persistNotebooks()
        }
    }

    func notes(in notebook: UUID) -> [PersonalNote] {
        notes.filter { $0.notebookID == notebook }.sorted { $0.updatedAt > $1.updatedAt }
    }

    func note(_ id: UUID) -> PersonalNote? { notes.first { $0.id == id } }

    @discardableResult
    func addNotebook(name: String, format: DictateFormat, symbol: String) -> Notebook {
        let nb = Notebook(id: UUID(), name: name, format: format, symbol: symbol, createdAt: Date())
        notebooks.append(nb)
        persistNotebooks()
        return nb
    }

    func updateNotebook(_ nb: Notebook) {
        guard let i = notebooks.firstIndex(where: { $0.id == nb.id }) else { return }
        notebooks[i] = nb
        persistNotebooks()
    }

    func deleteNotebook(_ id: UUID) {
        notebooks.removeAll { $0.id == id }
        notes.removeAll { $0.notebookID == id }
        persistNotebooks()
        persistNotes()
    }

    @discardableResult
    func addNote(_ body: String, format: DictateFormat, to notebook: UUID) -> PersonalNote {
        let now = Date()
        let n = PersonalNote(id: UUID(), notebookID: notebook, createdAt: now, updatedAt: now, body: body, format: format)
        notes.append(n)
        persistNotes()
        return n
    }

    func save(_ note: PersonalNote) {
        var n = note
        n.updatedAt = Date()
        if let i = notes.firstIndex(where: { $0.id == n.id }) { notes[i] = n } else { notes.append(n) }
        persistNotes()
    }

    /// Puts back a notebook exactly as it was (import). Returns it.
    @discardableResult
    func restore(_ nb: Notebook) -> Notebook {
        notebooks.removeAll { $0.id == nb.id }
        notebooks.append(nb)
        persistNotebooks()
        return nb
    }

    /// Puts back a note exactly as it was, dates included (import).
    func restore(_ note: PersonalNote) {
        notes.removeAll { $0.id == note.id }
        notes.append(note)
        persistNotes()
    }

    func deleteNote(_ id: UUID) {
        notes.removeAll { $0.id == id }
        persistNotes()
    }

    private func persistNotebooks() { write(notebooks, to: notebooksFile) }
    private func persistNotes() { write(notes, to: notesFile) }
    private func write<T: Encodable>(_ value: T, to url: URL) {
        guard let data = try? Self.encoder.encode(value) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }
    private static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }()
    private static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
}

/// Talk a note: the same recorder and uploads as Speak (up to 10:00, chunked),
/// with the notebook's format. The audio is deleted once the text is back.
@MainActor
final class NoteDictation: ObservableObject {
    enum Phase: Equatable { case idle, recording, working }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var startedAt: Date?
    @Published var error: String?

    private let recorder = ChunkedRecorder()
    private var job: DictationJob?
    private var format: DictateFormat = .text
    private var onText: ((String) -> Void)?
    private let api: DictateAPI
    private let onSignedOut: () -> Void

    init(api: DictateAPI, onSignedOut: @escaping () -> Void) {
        self.api = api
        self.onSignedOut = onSignedOut
        recorder.onChunk = { [weak self] chunk in self?.job?.add(chunk) }
        recorder.onAutoStop = { [weak self] last in self?.finish(last: last) }
    }

    /// Start, or stop and send. `onText` gets the finished text.
    func toggle(format: DictateFormat, onText: @escaping (String) -> Void) {
        switch phase {
        case .idle:
            self.format = format
            self.onText = onText
            Task { await start() }
        case .recording: finish(last: recorder.stop())
        case .working: break
        }
    }

    private func start() async {
        error = nil
        guard await ChunkedRecorder.requestPermission() else { error = L("error.mic_denied"); return }
        KeyboardSession.shared.end()
        do {
            job = DictationJob(api: api, source: Prefs.myLanguage)
            try recorder.start()
            startedAt = recorder.started
            phase = .recording
            UIApplication.shared.isIdleTimerDisabled = true
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        } catch {
            self.error = L("error.mic_failed")
        }
    }

    private func finish(last: ChunkedRecorder.Chunk?) {
        guard phase == .recording, let job else { return }
        UIApplication.shared.isIdleTimerDisabled = false
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        startedAt = nil
        self.job = nil
        phase = .working
        let format = self.format
        Task {
            do {
                // A note is in the speaker's own language and the chosen style.
                switch try await job.finish(last: last, style: Prefs.style, target: nil, format: format) {
                case .tooShort: error = L("error.too_short")
                case let .result(r): onText?(r.styled)
                }
            } catch let e as DictateError {
                if e == .signedOut { onSignedOut() }
                error = e.errorDescription
            } catch {
                self.error = error.localizedDescription
            }
            phase = .idle
        }
    }
}
