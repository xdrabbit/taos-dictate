import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var auth: AuthManager
    @State private var mine = Prefs.myLanguage
    @State private var other = Prefs.otherLanguage
    @State private var wordCount = SharedPrefs.words.count
    @State private var dialects = SharedPrefs.dialects
    @State private var exportURL: URL?
    @State private var importing = false
    @State private var transferMessage: String?
    @State private var confirmingDelete = false
    @State private var deleting = false
    @State private var deleteError: String?
    @AppStorage(Prefs.showSaidKey, store: SharedPrefs.store) private var showSaid = true
    @AppStorage(SharedPrefs.bothInMessageKey, store: SharedPrefs.store) private var bothInMessage = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { HelpView() } label: { Label(L("help.title"), systemImage: "questionmark.circle") }
                        .accessibilityIdentifier("help")
                    PrivacyPolicyButton(title: L("settings.privacy"))
                }
                Section {
                    Picker(L("settings.my_language"), selection: $mine) {
                        ForEach(Language.all) { Text($0.label).tag($0.code) }
                    }
                    dialectPicker(for: mine)
                    Picker(L("settings.other_language"), selection: $other) {
                        ForEach(Language.all.filter { $0.code != mine }) { Text($0.label).tag($0.code) }
                    }
                    dialectPicker(for: other)
                } header: { Text(L("settings.languages")) } footer: { Text(L("settings.dialect_help")) }
                Section {
                    Toggle(L("settings.show_said"), isOn: $showSaid)
                        .accessibilityIdentifier("showSaid")
                } footer: { Text(L("settings.show_said_help")) }
                Section {
                    Toggle(L("settings.both_in_message"), isOn: $bothInMessage)
                        .accessibilityIdentifier("bothInMessage")
                } footer: { Text(L("settings.both_in_message_help")) }
                Section {
                    NavigationLink {
                        OurWordsView()
                    } label: {
                        LabeledContent(L("words.title"), value: String(wordCount))
                    }
                } footer: { Text(L("words.footer")) }
                Section {
                    if let exportURL {
                        ShareLink(item: exportURL) { Label(L("transfer.export_ready"), systemImage: "square.and.arrow.up") }
                    } else {
                        Button { prepareExport() } label: { Label(L("transfer.export"), systemImage: "square.and.arrow.up") }
                    }
                    Button { importing = true } label: { Label(L("transfer.import"), systemImage: "square.and.arrow.down") }
                    Button {
                        Task {
                            if let s = await NotesBackup.restore() {
                                transferMessage = String(format: L("transfer.imported"), s.notes, s.liveNotes, s.notebooks)
                            } else {
                                transferMessage = L("backup.none")
                            }
                        }
                    } label: { Label(L("backup.restore"), systemImage: "icloud.and.arrow.down") }
                    LabeledContent(L("backup.title"), value: NotesBackup.lastBackup.map {
                        $0.formatted(date: .abbreviated, time: .shortened)
                    } ?? L("backup.never"))
                    .font(.footnote)
                    if let transferMessage { Text(transferMessage).font(.footnote).foregroundStyle(.secondary) }
                } header: { Text(L("transfer.title")) } footer: { Text(L("transfer.footer")) }
                KeyboardSetupSection()
                Section {
                    if case let .signedIn(email) = auth.state { Text(email).foregroundStyle(.secondary) }
                    SignOutButton().disabled(deleting)
                }
                Section {
                    Button(role: .destructive) { confirmingDelete = true } label: {
                        HStack {
                            Text(L("delete.button"))
                            if deleting { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(deleting)
                    .accessibilityIdentifier("deleteAccount")
                    if let deleteError { Text(deleteError).font(.footnote).foregroundStyle(.red) }
                } footer: { Text(L("delete.footer")) }
            }
            .navigationTitle(L("tab.settings"))
            .alert(L("delete.confirm_title"), isPresented: $confirmingDelete) {
                Button(L("delete.confirm_action"), role: .destructive) { deleteAccount() }
                Button(L("delete.cancel"), role: .cancel) {}
            } message: { Text(L("delete.confirm_message")) }
            .onAppear { wordCount = SharedPrefs.words.count }
            .onChange(of: mine) { _, v in
                Prefs.myLanguage = v
                if other == v { other = v == "es" ? "en" : "es" }
            }
            .onChange(of: other) { _, v in Prefs.otherLanguage = v }
            .onChange(of: dialects) { _, v in SharedPrefs.dialects = v }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                switch result {
                case let .success(url): runImport(url)
                case .failure: transferMessage = L("transfer.import_failed")
                }
            }
        }
    }

    private func deleteAccount() {
        deleting = true
        deleteError = nil
        Task {
            do {
                try await auth.deleteAccount()  // signs out on success: this screen goes away
            } catch {
                deleteError = (error as? LocalizedError)?.errorDescription ?? L("delete.failed")
            }
            deleting = false
        }
    }

    private func prepareExport() {
        do { exportURL = try NotesTransfer.exportFile(); transferMessage = nil }
        catch { transferMessage = L("transfer.export_failed") }
    }

    private func runImport(_ url: URL) {
        do {
            let s = try NotesTransfer.importFile(url)
            transferMessage = String(format: L("transfer.imported"), s.notes, s.liveNotes, s.notebooks)
            mine = Prefs.myLanguage
            other = Prefs.otherLanguage
            dialects = SharedPrefs.dialects
            wordCount = SharedPrefs.words.count
        } catch {
            transferMessage = L("transfer.import_failed")
        }
    }

    /// "Dialect" under a language, when the server knows regions for it.
    @ViewBuilder private func dialectPicker(for language: String) -> some View {
        if let regions = SharedPrefs.dialectRegions[language] {
            Picker(L("settings.dialect"), selection: Binding(
                get: { dialects[language] ?? "" },
                set: { dialects[language] = $0.isEmpty ? nil : $0 }
            )) {
                Text(L("settings.dialect_none")).tag("")
                ForEach(regions, id: \.self) { region in
                    Text(Locale.current.localizedString(forRegionCode: region) ?? region).tag(region)
                }
            }
            .padding(.leading, 16)
        }
    }
}

/// Names and words spelled the user's way. Kept on the phone (App Group, so the
/// keyboard's dictations use them too) and sent with every request.
struct OurWordsView: View {
    @State private var words = SharedPrefs.words
    @State private var draft = ""
    @FocusState private var typing: Bool

    var body: some View {
        List {
            Section {
                HStack {
                    TextField(L("words.placeholder"), text: $draft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($typing)
                        .onSubmit(add)
                    Button(L("words.add"), action: add)
                        .disabled(clean(draft).isEmpty)
                }
            } footer: { Text(L("words.help")) }
            if !words.isEmpty {
                Section {
                    ForEach(words, id: \.self) { Text($0) }
                        .onDelete { words.remove(atOffsets: $0); save() }
                }
            }
        }
        .navigationTitle(L("words.title"))
        .onAppear { typing = words.isEmpty }
    }

    private func clean(_ s: String) -> String {
        String(s.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
    }

    private func add() {
        let word = clean(draft)
        guard !word.isEmpty else { return }
        draft = ""
        guard !words.contains(where: { $0.caseInsensitiveCompare(word) == .orderedSame }), words.count < 50 else { return }
        words.insert(word, at: 0)
        save()
    }

    private func save() { SharedPrefs.words = words }
}
