import SwiftData
import SwiftUI

/// Style, snippets and the dictionary, shared with the Mac; how notes are taken; iCloud and the lock.
struct SettingsTab: View {
    @AppStorage("lockWithFaceID") private var lock = false
    @Query private var snippets: [Snippet]
    @Query private var words: [VocabEntry]
    @State private var debugPage = UserDefaults.standard.string(forKey: "settingsPage")
    @State private var inCloud = MeetingNotes.inCloud
    @State private var groq = Keychain.groqKey != nil
    @State private var claude = Keychain.claudeKey != nil
    @AppStorage(Prefs.Key.meetingCalendar) private var calendar = true
    @AppStorage(Prefs.Key.meetingLocation) private var location = true
    @AppStorage(Prefs.Key.keepRecording) private var keepRecording = true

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
                    ParakeetRow()
                    Toggle(isOn: $calendar) {
                        Item(symbol: "calendar", tint: .red, title: "Name it from Calendar")
                    }
                    Toggle(isOn: $location) {
                        Item(symbol: "location.fill", tint: .blue, title: "Note where you are")
                    }
                    Toggle(isOn: $keepRecording) {
                        Item(symbol: "waveform", tint: .pink, title: "Keep the recording")
                    }
                } header: {
                    Text("Taking notes")
                } footer: {
                    Text("The meeting on now in Calendar gives the note its title and people. The recording sits next to the note, so you can play any line back.")
                }

                Section {
                    NavigationLink { SyncPage(inCloud: inCloud, groq: groq, claude: claude) } label: {
                        Item(symbol: "icloud.fill", tint: .cyan, title: "iCloud and keys",
                             detail: inCloud ? (groq ? "On" : "No Groq key") : "Off")
                    }
                    Toggle(isOn: $lock) {
                        Item(symbol: "faceid", tint: .green, title: "Lock with Face ID")
                    }
                } header: {
                    Text("Privacy")
                } footer: {
                    Text(lock ? "Verbatim asks for Face ID or your passcode each time it opens." : "Anyone holding your unlocked iPhone can open Verbatim.")
                }

                Section {
                } footer: {
                    Text("Verbatim \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                        .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Settings")
            .toolbarTitleDisplayMode(.inlineLarge)
            #if DEBUG
            // -settingsPage style|snippets|dictionary|sync: opens that page, for checking it.
            .navigationDestination(item: $debugPage) { p in
                switch p {
                case "style": StyleView()
                case "snippets": SnippetsView()
                case "sync": SyncPage(inCloud: inCloud, groq: groq, claude: claude)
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

/// A row that opens a page: a coloured icon like the Settings app's, a title and what's in it.
private struct Item: View {
    let symbol: String
    let tint: Color
    let title: String
    var detail: String?

    var body: some View {
        HStack(spacing: 12) {
            Icon(symbol: symbol, tint: tint)
            Text(title)
            if let detail {
                Spacer()
                Text(detail).foregroundStyle(.secondary).font(.subheadline)
            }
        }
    }
}

/// The coloured square the Settings app puts in front of a row.
private struct Icon: View {
    let symbol: String
    let tint: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(tint.gradient, in: .rect(cornerRadius: 7))
    }
}

/// What iCloud carries between the Mac and this iPhone, and the keys that came with it. Everything here is set
/// on the Mac or in the iPhone's own Settings, so it only says where things stand and where to change them.
private struct SyncPage: View {
    let inCloud: Bool
    let groq: Bool
    let claude: Bool

    var body: some View {
        Form {
            Section {
                Status(ok: inCloud, title: "Meeting notes",
                       detail: inCloud ? "In the Verbatim folder in iCloud Drive, also in the Files app." : "Sign in to iCloud in the iPhone's Settings to see your Mac's notes.")
                Status(ok: true, title: "History, Dictionary and Snippets",
                       detail: "Your private iCloud database. A change on the Mac shows up here in a few seconds.")
            } header: {
                Text("iCloud")
            }

            Section {
                Status(ok: groq, title: "Groq",
                       detail: groq ? "Came over from your Mac with iCloud Keychain." : "Add it on your Mac in Settings → Speech and it comes over by itself.")
                Status(ok: claude, optional: true, title: "Anthropic",
                       detail: claude ? "Came over from your Mac with iCloud Keychain." : "Optional, for recaps by Claude. Add it on your Mac in Settings → Meetings.")
            } header: {
                Text("Keys")
            } footer: {
                Text("Keys stay in the Keychain, end-to-end encrypted. Verbatim has no server of its own: your audio goes only to the services above, or nowhere with Parakeet.")
            }
        }
        .navigationTitle("iCloud and keys")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One thing and whether it's working: a green tick, or a grey dash and what to do about it.
private struct Status: View {
    let ok: Bool
    var optional = false
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: ok ? "checkmark.circle.fill" : optional ? "minus.circle" : "exclamationmark.circle.fill")
                .foregroundStyle(ok ? .green : optional ? .secondary : .orange)
                .font(.body)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Parakeet on this iPhone: download it, see it come down, or delete it.
private struct ParakeetRow: View {
    private var models = LocalModels.shared

    var body: some View {
        let state = models.state(.parakeet)
        HStack(spacing: 12) {
            Icon(symbol: "cpu", tint: .purple)
            VStack(alignment: .leading, spacing: 2) {
                Text("Transcribe on this iPhone")
                switch state {
                case .ready: Text("Parakeet is here: nothing leaves the phone").font(.footnote).foregroundStyle(.secondary)
                case .downloading(let p):
                    ProgressView(value: p).frame(maxWidth: 160).padding(.vertical, 4)
                case .preparing: Text("Getting Parakeet ready, about a minute").font(.footnote).foregroundStyle(.secondary)
                case .failed(let why): Text(why).font(.footnote).foregroundStyle(.red).lineLimit(2)
                case .none: Text("Parakeet, \(LocalModel.parakeet.size). Without it, Groq writes it.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            switch state {
            case .ready:
                Menu {
                    Button("Delete Parakeet", systemImage: "trash", role: .destructive) { Task { await models.delete(.parakeet) } }
                } label: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title3)
                }
            case .downloading:
                Button("Stop") { models.cancel(.parakeet) }.buttonStyle(.bordered).controlSize(.small)
            case .preparing:
                ProgressView()
            case .none, .failed:
                Button("Get") { models.download(.parakeet) }.buttonStyle(.bordered).controlSize(.small).buttonBorderShape(.capsule)
            }
        }
    }
}
