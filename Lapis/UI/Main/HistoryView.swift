import SwiftData
import SwiftUI

struct HistoryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Dictation.date, order: .reverse) private var history: [Dictation]
    @State private var search = ""
    @State private var language = "all"
    @State private var selection: PersistentIdentifier?
    /// The list takes the keys once a row is clicked, so ⌘C and Delete act on it.
    @FocusState private var listFocused: Bool
    @State private var showInspector = false

    private var filtered: [Dictation] {
        history.filter { d in
            (language == "all" || d.language == language) &&
            (search.isEmpty || d.text.localizedCaseInsensitiveContains(search) || (d.appName ?? "").localizedCaseInsensitiveContains(search))
        }
    }

    private var sections: [(day: Date, items: [Dictation])] {
        let cal = Calendar.current
        var out: [(Date, [Dictation])] = []
        for d in filtered {
            let day = cal.startOfDay(for: d.date)
            if out.last?.0 == day { out[out.count - 1].1.append(d) } else { out.append((day, [d])) }
        }
        return out
    }

    private var selected: Dictation? {
        guard let selection else { return nil }
        return history.first { $0.persistentModelID == selection }
    }

    var body: some View {
        Group {
            if history.isEmpty {
                ContentUnavailableView {
                    Label { Text("Nothing dictated yet") } icon: { StrokeMark() }
                } description: {
                    Text("Everything you dictate is kept here, with what you said and what got pasted.")
                }
            } else if filtered.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("History").font(.pageTitle)
                            Text("Everything you dictated, with what you said and what got pasted. Click one to see both.")
                                .foregroundStyle(.secondary)
                        }
                        .padding(.bottom, 6)
                        ForEach(sections, id: \.day) { section in
                            SectionTitle(title: header(section.day), detail: summary(section.items))
                                .padding(.top, 6)
                            VStack(spacing: 0) {
                                ForEach(Array(section.items.enumerated()), id: \.element.persistentModelID) { i, d in
                                    if i > 0 { Divider().padding(.leading, 70) }
                                    HistoryRow(item: d, selected: selection == d.persistentModelID)
                                        .onTapGesture {
                                            selection = selection == d.persistentModelID ? nil : d.persistentModelID
                                            listFocused = true
                                        }
                                        .contextMenu {
                                            Button("Copy") { Paster.copy(d.text) }
                                            Divider()
                                            Button("Delete", role: .destructive) { delete(d) }
                                        }
                                }
                            }
                            .tile()
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 22)
                    .frame(maxWidth: 1100, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                // The details open with a dictation picked, instead of an empty panel taking a third of the page.
                .onChange(of: selection) { _, new in withAnimation(.snappy) { showInspector = new != nil } }
                // ⌘C copies the picked dictation and Delete removes it, as in a list.
                .focusable()
                .focused($listFocused)
                .focusEffectDisabled()
                .onCopyCommand { selected.map { [NSItemProvider(object: $0.text as NSString)] } ?? [] }
                .onDeleteCommand { if let s = selected { delete(s) } }
                .onExitCommand { selection = nil }
            }
        }
        .navigationTitle("History")
        .toolbarTitleDisplayMode(.inline)
        .searchable(text: $search, placement: .toolbar, prompt: "Search what you said")
        .toolbar {
            ToolbarItem {
                Picker("Language", selection: $language) {
                    Text("All languages").tag("all")
                    Text("English").tag("en")
                    Text("Italian").tag("it")
                }
                .pickerStyle(.menu)
            }
        }
        #if DEBUG
        .onAppear {
            if UserDefaults.standard.bool(forKey: "selectFirst") { selection = filtered.first?.persistentModelID }
        }
        #endif
        .inspector(isPresented: $showInspector) {
            HistoryInspector(item: selected) { delete($0) }
                .inspectorColumnWidth(min: 260, ideal: 300, max: 380)
        }
    }

    private func header(_ day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Today" }
        if cal.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }

    /// "12 dictations · 840 words"
    private func summary(_ items: [Dictation]) -> String {
        let words = items.reduce(0) { $0 + $1.words }
        return "\(items.count) \(items.count == 1 ? "dictation" : "dictations") · \(Format.number(words)) words"
    }

    private func delete(_ d: Dictation) {
        if selection == d.persistentModelID { selection = nil }
        context.delete(d)
        try? context.save()
    }
}

private struct HistoryRow: View {
    let item: Dictation
    let selected: Bool
    @State private var hover = false

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text(item.date.shortTime)
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 40, alignment: .leading)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 6) {
                Text(item.text).lineLimit(2).lineSpacing(2)
                HStack(spacing: 5) {
                    AppIconView(bundleID: item.appBundleID, size: 14)
                    Text(item.appName ?? "Unknown app")
                    Text("·").foregroundStyle(.tertiary)
                    Text("\(item.words) words")
                    if let wpm = item.wordsPerMinute {
                        Text("·").foregroundStyle(.tertiary)
                        Text("\(wpm) wpm")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(selected ? AnyShapeStyle(.fill.tertiary) : hover ? AnyShapeStyle(.fill.quinary) : AnyShapeStyle(.clear))
        .contentShape(.rect)
        .onHover { hover = $0 }
    }
}

private struct HistoryInspector: View {
    let item: Dictation?
    let onDelete: (Dictation) -> Void
    @AppStorage(Prefs.Key.typingWPM) private var typing = 40

    var body: some View {
        if let item {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Pasted").font(.caption).foregroundStyle(.secondary)
                        Text(item.text).textSelection(.enabled)
                    }
                    if item.raw != item.text {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("What you said").font(.caption).foregroundStyle(.secondary)
                            Text(item.raw).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                    Divider()
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                        row("App", item.appName ?? "Unknown")
                        row("When", item.date.formatted(date: .abbreviated, time: .shortened))
                        row("Language", Format.languageName(item.language))
                        row("Words", "\(item.words)")
                        row("Speaking", Format.duration(item.audioSeconds))
                        if let wpm = item.wordsPerMinute {
                            row("Speed", "\(wpm) words a minute" + (typing > 0 && wpm > typing ? ", \(String(format: "%.1f", Double(wpm) / Double(typing)))× your typing" : ""))
                        }
                        row("Ready in", Format.seconds(item.latencyMs))
                        row("Engine", EngineName.of(item.engine, device: "this Mac"))
                    }
                    .font(.callout)
                    HStack {
                        Button("Copy") { Paster.copy(item.text) }
                        Button("Delete", role: .destructive) { onDelete(item) }
                    }
                    .buttonStyle(.glass)
                }
                .padding(16)
            }
        } else {
            ContentUnavailableView {
                Label { Text("No selection") } icon: { StrokeMark() }
            } description: {
                Text("Pick a dictation to see what you said and what got pasted.")
            }
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        GridRow {
            Text(k).foregroundStyle(.secondary)
            Text(v)
        }
    }
}


extension Dictation {
    /// How fast you talked, in words a minute. nil for a take too short to say (a few words in a second or two
    /// gives 300 and more) or one with no audio length.
    var wordsPerMinute: Int? {
        guard audioSeconds >= 3, words >= 3 else { return nil }
        let wpm = Int((Double(words) / audioSeconds * 60).rounded())
        return wpm < 320 ? wpm : nil
    }
}
