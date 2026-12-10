import SwiftUI
import SwiftData

enum Page: String, CaseIterable, Identifiable {
    case home, stats, history, meetings, dictionary, snippets, style, commands
    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: "Home"
        case .stats: "Stats"
        case .history: "History"
        case .meetings: "Meetings"
        case .dictionary: "Dictionary"
        case .snippets: "Snippets"
        case .style: "Style"
        case .commands: "Commands"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house"
        case .stats: "chart.bar.xaxis"
        case .history: "clock"
        case .meetings: "video"
        case .dictionary: "character.book.closed"
        case .snippets: "text.quote"
        case .style: "textformat"
        case .commands: "command"
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .home: "1"
        case .stats: "2"
        case .history: "3"
        case .meetings: "4"
        case .dictionary: "5"
        case .snippets: "6"
        case .style: "7"
        case .commands: "8"
        }
    }
}

struct MainView: View {
    @SceneStorage("page") private var page: Page = .home
    /// Shows this page instead of the stored one (screenshots, which run outside a scene).
    var shown: Page? = nil

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { Optional(shown ?? page) }, set: { if let p = $0 { page = p } })) {
                ForEach(Page.allCases) { p in
                    Label(p.title, systemImage: p.symbol).tag(p)
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
            #if DEBUG
            .onAppear {
                if let p = UserDefaults.standard.string(forKey: "page").flatMap(Page.init(rawValue:)) { page = p }
            }
            #endif
            .safeAreaInset(edge: .bottom) { SidebarFooter() }
        } detail: {
            switch shown ?? page {
            case .home: HomeView()
            case .stats: StatsView()
            case .history: HistoryView()
            case .meetings: MeetingsView()
            case .dictionary: DictionaryView()
            case .snippets: SnippetsView()
            case .style: StyleView()
            case .commands: CommandsView()
            }
        }
        .background {
            // ⌘1 to ⌘4 switch pages.
            ForEach(Page.allCases) { p in
                Button("") { page = p }.keyboardShortcut(p.shortcut, modifiers: .command).hidden()
            }
        }
        .onChange(of: MeetingLink.shared.url, initial: true) { _, new in if new != nil { page = .meetings } }
        .frame(minWidth: 820, minHeight: 640)
    }
}

private struct SidebarFooter: View {
    @AppStorage(Shortcut.dictate.prefKey) private var dictateKey = Shortcut.dictate.standard.rawValue
    @AppStorage(Shortcut.command.prefKey) private var commandKey = Shortcut.command.standard.rawValue
    @AppStorage(Shortcut.translate.prefKey) private var translateKey = Shortcut.translate.standard.rawValue

    /// The shortcuts that are on (the stored keys above are only read so this redraws when they change).
    private var keys: [(key: String, what: String, help: String)] {
        _ = (dictateKey, commandKey, translateKey)
        let help: [Shortcut: String] = [
            .dictate: "twice and speak; once more to paste",
            .command: "twice and say what to do with the selection, or ask about the screen",
            .translate: "twice and speak: it's pasted in the other language",
        ]
        return Shortcut.allCases.filter { $0.key != .off }.map { s in
            (s.key.cap, s.title, "Press \(s.key.phrase) \(help[s] ?? "")")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            EngineStatus()
            // The right-hand key, twice: one word each, the rest on hover.
            VStack(alignment: .leading, spacing: 5) {
                ForEach(keys, id: \.key) { k in
                    HStack(spacing: 8) {
                        KeyCaps(keys: [k.key, k.key])
                        Text(k.what).font(.caption).foregroundStyle(.secondary)
                    }
                    .help(k.help)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.bottom, 16)
    }
}

#if DEBUG
#Preview {
    MainView()
        .environment(DictationController.shared)
        .modelContainer(Store.container)
        .frame(width: 1080, height: 820)
}
#endif
