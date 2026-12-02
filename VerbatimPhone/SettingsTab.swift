import SwiftData
import SwiftUI

/// Style, snippets and the dictionary, shared with the Mac; what's synced; the lock.
struct SettingsTab: View {
    @AppStorage("lockWithFaceID") private var lock = false
    @Query private var snippets: [Snippet]
    @Query private var words: [VocabEntry]
    @State private var debugPage = UserDefaults.standard.string(forKey: "settingsPage")
    @State private var inCloud = MeetingNotes.inCloud
    @State private var groq = Keychain.groqKey != nil
    @State private var claude = Keychain.claudeKey != nil

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { StyleView() } label: {
                        Item(symbol: "textformat", tint: .orange, title: "Style", detail: "How you sound in each app")
                    }
                    NavigationLink { SnippetsView() } label: {
                        Item(symbol: "text.badge.plus", tint: .green, title: "Snippets", detail: "\(snippets.count) saved")
                    }
                    NavigationLink { DictionaryView() } label: {
                        Item(symbol: "character.book.closed.fill", tint: .blue, title: "Dictionary", detail: "\(words.count) words")
                    }
                } header: {
                    Text("Dictation")
                } footer: {
                    Text("The same as on your Mac: a change here is there in a few seconds.")
                }

                Section {
                    Row(symbol: inCloud ? "icloud" : "icloud.slash", title: "Meetings",
                        detail: inCloud ? "The Verbatim folder in iCloud Drive, also in Files." : "Sign in to iCloud in Settings to see your Mac's notes.")
                    Row(symbol: "clock.arrow.circlepath", title: "History, Dictionary and snippets",
                        detail: "Your private iCloud database. Changes on the Mac arrive in a few seconds.")
                } header: { Text("iCloud") }

                Section {
                    Row(symbol: groq ? "checkmark.circle.fill" : "key", title: "Groq",
                        detail: groq ? "From iCloud Keychain." : "Add it on your Mac in Settings → Speech; it comes over by itself.")
                    Row(symbol: claude ? "checkmark.circle.fill" : "key", title: "Anthropic",
                        detail: claude ? "From iCloud Keychain." : "Optional. Add it on your Mac in Settings → Meetings.")
                } header: { Text("Keys") }

                Section {
                    Toggle("Lock with Face ID", isOn: $lock)
                } footer: {
                    Text("Asks for Face ID or your passcode each time you open Verbatim.")
                }

                Section {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                }
            }
            .navigationTitle("Settings")
            #if DEBUG
            // -settingsPage style|snippets|dictionary: opens that page, for checking it.
            .navigationDestination(item: $debugPage) { p in
                switch p {
                case "style": StyleView()
                case "snippets": SnippetsView()
                default: DictionaryView()
                }
            }
            #endif
            .onReceive(NotificationCenter.default.publisher(for: MeetingNotes.folderChanged)) { _ in inCloud = MeetingNotes.inCloud }
            .onAppear {
                groq = Keychain.groqKey != nil
                claude = Keychain.claudeKey != nil
            }
        }
    }
}

private struct Row: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: symbol)
        }
    }
}

/// A row that opens a page: a coloured icon like the Settings app's, a title and what's in it.
private struct Item: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(tint.gradient, in: .rect(cornerRadius: 7))
            Text(title)
            Spacer()
            Text(detail).foregroundStyle(.secondary).font(.subheadline)
        }
    }
}
