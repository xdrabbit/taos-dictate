import SwiftUI

/// Every screen the Notes stacks can go to, by id only. One kind of link and
/// one destination per stack: mixing destination-closure links with value
/// links, or using whole notes as values (their hash changes on every edit),
/// made SwiftUI push two screens for one tap.
enum NoteRoute: Hashable {
    case notebook(UUID)
    case personal(UUID)
    case liveList
    case live(UUID)
}

/// Notebooks: personal notes you talk into. Live sessions show up here too, as
/// the built-in Live notebook, so one search covers everything.
struct NotebooksView: View {
    @ObservedObject var dictation: NoteDictation
    @ObservedObject var live: LiveModel
    @ObservedObject private var store = NotebookStore.shared
    @ObservedObject private var liveNotes = NotesStore.shared
    @State private var query = ""
    @State private var editing: Notebook?
    @State private var creating = false
    @State private var path: [NoteRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if query.isEmpty {
                    Section {
                        ForEach(store.notebooks) { nb in
                            NavigationLink(value: NoteRoute.notebook(nb.id)) {
                                notebookRow(nb.name, symbol: nb.symbol, count: store.notes(in: nb.id).count,
                                            detail: nb.format.label)
                            }
                            .swipeActions {
                                Button(L("notebook.edit")) { editing = nb }.tint(.gray)
                            }
                        }
                        NavigationLink(value: NoteRoute.liveList) {
                            notebookRow(L("tab.live"), symbol: "waveform", count: liveNotes.notes.count,
                                        detail: L("notebook.live_detail"))
                        }
                    }
                    Section {
                        Button { creating = true } label: { Label(L("notebook.new"), systemImage: "plus") }
                    }
                } else {
                    searchResults
                }
            }
            .searchable(text: $query, prompt: L("notebook.search"))
            .navigationTitle(L("tab.notebooks"))
            .navigationDestination(for: NoteRoute.self) { route in
                switch route {
                case let .notebook(id): NotebookView(notebookID: id, dictation: dictation, path: $path)
                case let .personal(id): PersonalNoteView(noteID: id, dictation: dictation)
                case .liveList: NotesListView(model: live)
                case let .live(id): NoteDetailView(model: live, id: id)
                }
            }
            .sheet(isPresented: $creating) { NotebookEditor(notebook: nil) }
            .sheet(item: $editing) { NotebookEditor(notebook: $0) }
        }
    }

    private func notebookRow(_ name: String, symbol: String, count: Int, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).frame(width: 28).foregroundStyle(Color.taosAccent)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(count)").foregroundStyle(.secondary).monospacedDigit()
        }
    }

    @ViewBuilder private var searchResults: some View {
        let personal = store.notes.filter { $0.matches(query) }.sorted { $0.updatedAt > $1.updatedAt }
        let lives = liveNotes.notes.filter { $0.matches(query) }
        if personal.isEmpty && lives.isEmpty {
            ContentUnavailableView.search(text: query)
        }
        if !personal.isEmpty {
            Section(L("tab.notebooks")) {
                ForEach(personal) { n in
                    NavigationLink(value: NoteRoute.personal(n.id)) { PersonalNoteRow(note: n) }
                }
            }
        }
        if !lives.isEmpty {
            Section(L("tab.live")) {
                ForEach(lives) { n in NavigationLink(value: NoteRoute.live(n.id)) { NoteRow(note: n) } }
            }
        }
    }
}

/// One notebook: its notes, newest first, and a big mic to talk a new one.
struct NotebookView: View {
    let notebookID: UUID
    @ObservedObject var dictation: NoteDictation
    @Binding var path: [NoteRoute]
    @ObservedObject private var store = NotebookStore.shared
    @State private var format: DictateFormat = .text

    var body: some View {
        let notebook = store.notebooks.first { $0.id == notebookID }
        let notes = store.notes(in: notebookID)
        VStack(spacing: 0) {
            List {
                ForEach(notes) { n in NavigationLink(value: NoteRoute.personal(n.id)) { PersonalNoteRow(note: n) } }
                    .onDelete { idx in idx.map { notes[$0].id }.forEach(store.deleteNote) }
            }
            .overlay {
                if notes.isEmpty {
                    ContentUnavailableView(L("notebook.empty"), systemImage: notebook?.symbol ?? "note.text",
                                           description: Text(L("notebook.empty_help")))
                }
            }
            NoteMicBar(dictation: dictation, format: $format, label: L("notebook.talk_note")) { text in
                path.append(.personal(store.addNote(text, format: format, to: notebookID).id))
            }
        }
        .navigationTitle(notebook?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { path.append(.personal(store.addNote("", format: format, to: notebookID).id)) } label: {
                    Image(systemName: "square.and.pencil")
                }
                .accessibilityLabel(L("notebook.type_note"))
            }
        }
        .onAppear { format = notebook?.format ?? .text }
    }
}

struct PersonalNoteRow: View {
    let note: PersonalNote
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(note.title).font(.headline).lineLimit(1)
            HStack(spacing: 6) {
                Image(systemName: note.format.symbol)
                Text(note.updatedAt.formatted(date: .abbreviated, time: .shortened))
            }
            .font(.caption).foregroundStyle(.secondary)
            if !note.preview.isEmpty {
                Text(note.preview).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

/// One note: a checklist when it is a pure list, otherwise text. Edit to type;
/// the mic adds to the end ("add eggs and milk").
struct PersonalNoteView: View {
    let noteID: UUID
    @ObservedObject var dictation: NoteDictation
    @ObservedObject private var store = NotebookStore.shared
    @State private var editing = false
    @State private var draft = ""
    @State private var format: DictateFormat = .text
    @State private var copied = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let note = store.note(noteID) {
            VStack(spacing: 0) {
                Group {
                    if editing || note.body.isEmpty {
                        TextEditor(text: $draft)
                            .padding(.horizontal, 12)
                            .onAppear { draft = note.body; editing = true }
                    } else if let items = Checklist.items(note.body) {
                        checklist(note, items)
                    } else {
                        ScrollView {
                            Text(note.format == .markdown ? markdown(note.body) : AttributedString(note.body))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding().readableWidth()
                        }
                    }
                }
                .frame(maxHeight: .infinity)
                actions(note)
                NoteMicBar(dictation: dictation, format: $format, label: L("notebook.add_by_voice")) { text in
                    var n = store.note(noteID) ?? note
                    let base = editing ? draft : n.body
                    n.body = base.isEmpty ? text : base.trimmingCharacters(in: .newlines) + (format == .text ? "\n\n" : "\n") + text
                    store.save(n)
                    draft = n.body
                }
            }
            .navigationTitle(note.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L(editing ? "notebook.done" : "notebook.edit")) {
                        if editing { commit(note) } else { draft = note.body; editing = true }
                    }
                }
            }
            .onAppear { format = note.format }
            .onDisappear { if editing { commit(note) } }
        } else {
            ContentUnavailableView(L("notebook.empty"), systemImage: "note.text")
        }
    }

    private func commit(_ note: PersonalNote) {
        editing = false
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { store.deleteNote(note.id); return }
        guard text != note.body else { return }
        var n = note
        n.body = text
        store.save(n)
    }

    private func checklist(_ note: PersonalNote, _ items: [Checklist.Item]) -> some View {
        List {
            ForEach(items) { item in
                Button {
                    var n = note
                    n.body = Checklist.toggle(note.body, line: item.id)
                    store.save(n)
                    UISelectionFeedbackGenerator().selectionChanged()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(item.done ? Color.taosAccent : .secondary)
                        Text(item.text)
                            .strikethrough(item.done)
                            .foregroundStyle(item.done ? .secondary : .primary)
                    }
                }
                .buttonStyle(.plain)
            }
            if items.contains(where: \.done) {
                Button(L("notebook.clear_done"), role: .destructive) {
                    var n = note
                    n.body = Checklist.clearDone(note.body)
                    if n.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { store.deleteNote(n.id); dismiss() }
                    else { store.save(n) }
                }
            }
        }
        .listStyle(.plain)
    }

    private func actions(_ note: PersonalNote) -> some View {
        HStack(spacing: 12) {
            Button {
                UIPasteboard.general.string = editing ? draft : note.body
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                copied = true
                Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
            } label: {
                Label(L(copied ? "result.copied" : "result.copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(BigButton())
            ShareLink(item: editing ? draft : note.body) {
                Label(L("result.share"), systemImage: "square.and.arrow.up")
            }
            .buttonStyle(BigButton(color: .secondary))
            ReadAloudButton(text: Checklist.spoken(editing ? draft : note.body), lang: nil)
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .disabled((editing ? draft : note.body).isEmpty)
    }

    private func markdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }
}

/// The mic strip at the bottom of a notebook or a note, with its format menu.
struct NoteMicBar: View {
    @ObservedObject var dictation: NoteDictation
    @Binding var format: DictateFormat
    let label: String
    let onText: (String) -> Void

    var body: some View {
        VStack(spacing: 6) {
            if let error = dictation.error {
                Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
            }
            HStack(spacing: 16) {
                Menu {
                    Picker(L("format.title"), selection: $format) {
                        ForEach(DictateFormat.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
                    }
                } label: {
                    Label(format.label, systemImage: format.symbol)
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Color.secondary.opacity(0.15), in: Capsule())
                }
                .disabled(dictation.phase != .idle)

                Button { dictation.toggle(format: format, onText: onText) } label: {
                    ZStack {
                        Circle()
                            .fill(dictation.phase == .recording ? Color.red : Color.taosAccent)
                            .frame(width: 64, height: 64)
                        if dictation.phase == .working {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: dictation.phase == .recording ? "stop.fill" : "mic.fill")
                                .font(.system(size: 26, weight: .bold)).foregroundStyle(.white)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(dictation.phase == .working)
                .accessibilityLabel(label)

                Group {
                    if let start = dictation.startedAt {
                        TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                            let s = Int(ctx.date.timeIntervalSince(start))
                            Text(String(format: "%d:%02d", s / 60, s % 60)).monospacedDigit()
                        }
                    } else {
                        Text(dictation.phase == .working ? L("speak.working") : label)
                    }
                }
                .font(.footnote).foregroundStyle(.secondary)
                .frame(minWidth: 90, alignment: .leading)
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }
}

/// New notebook, or rename / change format / delete one.
struct NotebookEditor: View {
    let notebook: Notebook?
    @ObservedObject private var store = NotebookStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var format: DictateFormat = .text
    @State private var symbol = "book"
    @State private var confirmDelete = false

    private static let symbols = ["book", "person", "briefcase", "cart", "house", "heart", "lightbulb",
                                  "graduationcap", "airplane", "fork.knife", "dumbbell", "star"]

    var body: some View {
        NavigationStack {
            Form {
                TextField(L("notebook.name"), text: $name)
                Picker(L("notebook.default_format"), selection: $format) {
                    ForEach(DictateFormat.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
                }
                Section(L("notebook.icon")) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                        ForEach(Self.symbols, id: \.self) { s in
                            Image(systemName: s)
                                .font(.title3)
                                .frame(width: 40, height: 40)
                                .background(symbol == s ? Color.taosAccent.opacity(0.2) : .clear, in: Circle())
                                .onTapGesture { symbol = s }
                        }
                    }
                }
                if notebook != nil {
                    Section {
                        Button(L("notebook.delete"), role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .navigationTitle(L(notebook == nil ? "notebook.new" : "notebook.edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("notebook.cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("notebook.save")) { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .confirmationDialog(L("notebook.delete_confirm"), isPresented: $confirmDelete, titleVisibility: .visible) {
                Button(L("notebook.delete"), role: .destructive) {
                    if let nb = notebook { store.deleteNotebook(nb.id) }
                    dismiss()
                }
            }
            .onAppear {
                if let nb = notebook { name = nb.name; format = nb.format; symbol = nb.symbol }
            }
        }
    }

    private func save() {
        let clean = String(name.trimmingCharacters(in: .whitespaces).prefix(40))
        if var nb = notebook {
            nb.name = clean; nb.format = format; nb.symbol = symbol
            store.updateNotebook(nb)
        } else {
            store.addNotebook(name: clean, format: format, symbol: symbol)
        }
        dismiss()
    }
}
