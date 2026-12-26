import SwiftUI

/// What TAOS does, one topic per feature: a line each, opening to three short steps.
/// The words are help.<topic>.* in Localizable.strings; keep them true to the app.
enum HelpTopic: String, CaseIterable, Identifiable {
    case speak, change, keyboard, live, notebooks, decoder, yours

    var id: String { rawValue }
    var title: String { L("help.\(rawValue).title") }
    var steps: [String] { (1...3).map { L("help.\(rawValue).\($0)") } }
    var symbol: String {
        switch self {
        case .speak: "mic.fill"
        case .change: "globe"
        case .keyboard: "keyboard"
        case .live: "waveform"
        case .notebooks: "book.closed"
        case .decoder: "text.magnifyingglass"
        case .yours: "character.book.closed"
        }
    }
}

/// The YouTube tutorial, one video per app language. A language without a video
/// (or a topic without a chapter) shows no Watch button.
struct HelpVideo {
    let youTubeID: String
    /// Where each topic starts, in seconds: the same list as the video's chapters.
    let chapters: [HelpTopic: Int]

    static let all: [String: HelpVideo] = [:]

    static var current: HelpVideo? { all[Bundle.main.preferredLocalizations.first ?? "en"] }

    func url(_ topic: HelpTopic) -> URL? {
        chapters[topic].flatMap { URL(string: "https://youtu.be/\(youTubeID)?t=\($0)") }
    }
}

struct HelpView: View {
    @State private var open: HelpTopic?

    init(open: HelpTopic? = nil) { _open = State(initialValue: open) }

    var body: some View {
        List {
            Section {
                ForEach(HelpTopic.allCases) { topic in
                    DisclosureGroup(isExpanded: Binding(
                        get: { open == topic },
                        set: { on in withAnimation { open = on ? topic : nil } }
                    )) {
                        ForEach(Array(topic.steps.enumerated()), id: \.offset) { i, step in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text("\(i + 1)").font(.callout.bold().monospacedDigit()).foregroundStyle(Color.taosAccent)
                                Text(step).font(.callout)
                            }
                            .accessibilityElement(children: .combine)
                        }
                        if let url = HelpVideo.current?.url(topic) {
                            Link(destination: url) { Label(L("help.watch"), systemImage: "play.circle.fill") }
                        }
                    } label: {
                        Label(topic.title, systemImage: topic.symbol).font(.headline).padding(.vertical, 6)
                    }
                    .accessibilityIdentifier("help.\(topic.rawValue)")
                }
            } header: { Text(L("help.intro")).textCase(nil).font(.subheadline) }
        }
        .navigationTitle(L("help.title"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The help list on its own, from the ? on Speak.
struct HelpSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            HelpView(open: .speak).toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(L("notebook.done")) { dismiss() } }
            }
        }
    }
}
