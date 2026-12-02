import SwiftData
import SwiftUI

/// Names and jargon the speech model should get right: the ones you added, and the ones learned from your fixes.
struct DictionaryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \VocabEntry.added, order: .reverse) private var entries: [VocabEntry]
    @State private var newWord = ""
    @State private var newHeard = ""
    @State private var search = ""
    @FocusState private var addFocused: Bool

    private var shown: [VocabEntry] {
        search.isEmpty ? entries : entries.filter {
            $0.word.localizedCaseInsensitiveContains(search) || $0.heardAs.contains { $0.localizedCaseInsensitiveContains(search) }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Dictionary").font(.pageTitle)
                    Text("Names and jargon you use, so they come out spelled right. Fix a word after it's pasted and it's learned here too.")
                        .foregroundStyle(.secondary)
                }
                .padding(.bottom, 4)

                addBar

                if entries.isEmpty {
                    ContentUnavailableView {
                        Label("No words yet", systemImage: "character.book.closed")
                    } description: {
                        Text("Add a name above, or fix a word after it's pasted.")
                    }
                    .padding(.top, 30)
                } else if shown.isEmpty {
                    ContentUnavailableView.search(text: search).padding(.top, 30)
                } else {
                    let mine = shown.filter { !$0.learned }
                    let learned = shown.filter(\.learned)
                    if !mine.isEmpty { group("Added by you", mine) }
                    if !learned.isEmpty { group("Learned from your fixes", learned) }
                    Text("\(PageLayout.isPhone ? "Tap" : "Click") a word to change how it's written: it's pasted exactly like that. “Always swap” replaces its “heard as” spellings with it every time; off, the cleanup model is only told about the word and decides.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, PageLayout.margin)
            .padding(.vertical, 22)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Dictionary")
        .toolbarTitleDisplayMode(.inline)
        #if os(macOS)
        .searchable(text: $search, placement: .toolbar, prompt: "Search words")
        #else
        .searchable(text: $search, prompt: "Search words")
        #endif
    }

    private var addBar: some View {
        #if os(macOS)
        HStack(spacing: 10) {
            Image(systemName: "plus.circle.fill").foregroundStyle(.tint).font(.title3)
            TextField("Word or name", text: $newWord)
                .focused($addFocused)
                .onSubmit(add)
            Divider().frame(height: 18)
            TextField("Heard as, if it comes out wrong (optional)", text: $newHeard)
                .onSubmit(add)
            addButton
        }
        .textFieldStyle(.plain)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .tile()
        #else
        VStack(alignment: .leading, spacing: 0) {
            TextField("Word or name", text: $newWord)
                .focused($addFocused)
                .textInputAutocapitalization(.never)
                .onSubmit(add)
                .padding(.vertical, 10)
            Divider()
            HStack {
                TextField("Heard as (optional)", text: $newHeard)
                    .textInputAutocapitalization(.never)
                    .onSubmit(add)
                addButton
            }
            .padding(.vertical, 6)
        }
        .padding(.horizontal, 14)
        .tile()
        #endif
    }

    private var addButton: some View {
            Button("Add", action: add)
                .buttonStyle(.glass)
                .disabled(newWord.trimmingCharacters(in: .whitespaces).isEmpty)
                .keyboardShortcut(.defaultAction)
    }

    private func group(_ title: String, _ items: [VocabEntry]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: title, detail: items.count == 1 ? "1 word" : "\(items.count) words")
                .padding(.top, 8)
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.persistentModelID) { i, e in
                    if i > 0 { Divider().padding(.leading, 16) }
                    WordRow(entry: e, save: { try? context.save() }, delete: { delete(e) })
                }
            }
            .tile()
        }
    }

    private func add() {
        guard Vocabulary.add(word: newWord, heardAs: newHeard.isEmpty ? nil : newHeard, in: context) != nil else { return }
        newWord = ""
        newHeard = ""
        addFocused = true
    }

    private func delete(_ e: VocabEntry) {
        context.delete(e)
        try? context.save()
    }
}

private struct WordRow: View {
    let entry: VocabEntry
    let save: () -> Void
    let delete: () -> Void
    @State private var hover = false
    @State private var editing = false
    @State private var word = ""
    @State private var heard = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 12) {
            if editing { editor } else { label }
            Spacer(minLength: 12)
            if !editing && !entry.heardAs.isEmpty {
                Toggle("Always swap", isOn: Binding(get: { entry.alwaysReplace }, set: { entry.alwaysReplace = $0; save() }))
                    .toggleStyle(.switch).controlSize(.mini)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize()
                    .help("On: whenever one of its “heard as” spellings comes out, it's replaced with this word, exactly as written here. Off: the cleanup model is only told about the word and decides.")
            }
            if editing {
                Button("Cancel") { editing = false }
                Button("Save", action: commit).buttonStyle(.glass).keyboardShortcut(.defaultAction)
            } else {
                #if os(macOS)
                Button(action: delete) { Image(systemName: "trash").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
                    .help("Delete")
                    .opacity(hover ? 1 : 0)
                #endif
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .contentShape(.rect)
        .onHover { hover = $0 }
        .contextMenu {
            Button("Edit", action: edit)
            Button("Delete", role: .destructive, action: delete)
        }
    }

    /// The word and its spellings: click to change them.
    private var label: some View {
        Button(action: edit) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.word).font(.body.weight(.medium))
                    .underline(hover, color: .secondary.opacity(0.5))
                if !entry.heardAs.isEmpty {
                    Text("heard as " + entry.heardAs.map { "“\($0)”" }.joined(separator: ", "))
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Click to change how it's written, or what it's heard as")
    }

    private var editor: some View {
        HStack(spacing: 10) {
            TextField("Word", text: $word)
                .font(.body.weight(.medium))
                .focused($focused)
                .frame(maxWidth: 220)
            Divider().frame(height: 18)
            TextField("Heard as, separated by commas", text: $heard)
        }
        .textFieldStyle(.plain)
        .onSubmit(commit)
        #if os(macOS)
        .onExitCommand { editing = false }
        #endif
    }

    private func edit() {
        word = entry.word
        heard = entry.heardAs.joined(separator: ", ")
        editing = true
        focused = true
    }

    private func commit() {
        let w = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty else { editing = false; return }
        var spellings: [String] = []
        for h in heard.split(separator: ",") {
            let h = h.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !h.isEmpty, h != w.lowercased(), !spellings.contains(h) { spellings.append(h) }
        }
        entry.word = w
        entry.heardAs = spellings
        if spellings.isEmpty { entry.alwaysReplace = false }
        save()
        editing = false
    }
}
