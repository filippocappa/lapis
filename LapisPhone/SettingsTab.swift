import SwiftData
import SwiftUI

/// Style, snippets and the dictionary, shared with the Mac; how notes are taken; iCloud and the lock.
struct SettingsTab: View {
    @AppStorage("lockWithFaceID") private var lock = false
    @Query private var snippets: [Snippet]
    @Query private var words: [VocabEntry]
    @State private var debugPage = UserDefaults.standard.string(forKey: "settingsPage")
    @State private var inCloud = MeetingNotes.inCloud
    @AppStorage(Prefs.Key.speechEngine) private var speech = "groq"
    @AppStorage(Prefs.Key.textService) private var text = "groq"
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
                    NavigationLink { KeyboardPage() } label: {
                        Item(symbol: "keyboard.fill", tint: .gray, title: "Keyboard",
                             detail: KeyboardMic.shared.state == .off ? nil : "Mic ready")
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
                    NavigationLink { BatteryPage() } label: {
                        Item(symbol: "battery.75percent", tint: .green, title: "Battery",
                             detail: BatteryLog.perHour.map { String(format: "%.0f%% an hour", $0) })
                    }
                } header: {
                    Text("Taking notes")
                } footer: {
                    Text("The meeting on now in Calendar gives the note its title and people. The recording sits next to the note, so you can play any line back.")
                }

                Section {
                    NavigationLink { ServicesPage() } label: {
                        Item(symbol: "cloud.fill", tint: .cyan, title: "Services", detail: servicesDetail)
                    }
                    NavigationLink { SyncPage(inCloud: inCloud) } label: {
                        Item(symbol: "icloud.fill", tint: .blue, title: "iCloud", detail: inCloud ? "On" : "Off")
                    }
                    Toggle(isOn: $lock) {
                        Item(symbol: "faceid", tint: .green, title: "Lock with Face ID")
                    }
                } header: {
                    Text("Privacy")
                } footer: {
                    Text(lock ? "Lapis asks for Face ID or your passcode each time it opens." : "Anyone holding your unlocked iPhone can open Lapis.")
                }

                Section {
                } footer: {
                    Text("Lapis \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                        .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Settings")
            .toolbarTitleDisplayMode(.inlineLarge)
            #if DEBUG
            // -settingsPage style|snippets|dictionary|sync|battery: opens that page, for checking it.
            .navigationDestination(item: $debugPage) { p in
                switch p {
                case "style": StyleView()
                case "snippets": SnippetsView()
                case "sync": SyncPage(inCloud: inCloud)
                case "services": ServicesPage()
                case "keyboard": KeyboardPage()
                case "battery": BatteryPage()
                default: DictionaryView()
                }
            }
            #endif
            .onReceive(NotificationCenter.default.publisher(for: MeetingNotes.folderChanged)) { _ in inCloud = MeetingNotes.inCloud }
        }
    }

    /// "Deepgram · Gemini", or one name when both are the same.
    private var servicesDetail: String {
        let s = SpeechService(rawValue: speech) ?? .groq, t = TextService(rawValue: text) ?? .groq
        let heard = s == .local ? "iPhone" : s.name, written = t == .local ? "iPhone" : t.name
        return heard == written ? heard : "\(heard) · \(written)"
    }
}

/// A row that opens a page: a coloured icon like the Settings app's, a title and what's in it.
struct Item: View {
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
struct Icon: View {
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

/// What iCloud carries between the Mac and this iPhone.
private struct SyncPage: View {
    let inCloud: Bool

    var body: some View {
        Form {
            Section {
                Status(ok: inCloud, title: "Meeting notes",
                       detail: inCloud ? "In the Lapis folder in iCloud Drive, also in the Files app." : "Sign in to iCloud in the iPhone's Settings to see your Mac's notes.")
                Status(ok: true, title: "History, Dictionary and Snippets",
                       detail: "Your private iCloud database. A change on the Mac shows up here in a few seconds.")
                Status(ok: true, title: "Keys and services",
                       detail: "In iCloud Keychain, end-to-end encrypted. A key added on the Mac works here, and the other way round.")
            }
        }
        .navigationTitle("iCloud")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Who hears and who writes: the service for transcription, the one for cleanup and recaps, their keys and
/// models. The same choices as on the Mac, kept in step through iCloud.
private struct ServicesPage: View {
    @AppStorage(Prefs.Key.speechEngine) private var speechChoice = "groq"
    @AppStorage(Prefs.Key.textService) private var textChoice = "groq"
    @AppStorage(Prefs.Key.recapService) private var recapChoice = ""
    private var models = LocalModels.shared

    private var speech: SpeechService { SpeechService(rawValue: speechChoice) ?? .groq }
    private var text: TextService { TextService(rawValue: textChoice) ?? .groq }
    private var recap: TextService { TextService(rawValue: recapChoice).flatMap { $0 == .local ? nil : $0 } ?? text }

    var body: some View {
        Form {
            Section {
                Picker("Service", selection: $speechChoice) {
                    ForEach(SpeechService.allCases) { s in
                        Text(s == .local ? "Only this iPhone" : s.name).tag(s.rawValue)
                    }
                }
                .onChange(of: speechChoice) { SyncedStyle.push(Prefs.Key.speechEngine) }
                if speech != .local {
                    ServiceKeyField(speech).id(speech.rawValue)
                }
            } header: {
                Text("Transcription")
            } footer: {
                Text(speechFooter)
            }

            Section {
                Picker("Service", selection: $textChoice) {
                    ForEach(TextService.allCases) { t in
                        Text(t == .local ? "On this iPhone" : t.name).tag(t.rawValue)
                    }
                }
                .onChange(of: textChoice) { SyncedStyle.push(Prefs.Key.textService) }
                // One key for both when it's the same service (Groq, OpenAI).
                if text != .local, text.account != speech.account {
                    ServiceKeyField(text).id(text.rawValue)
                }
            } header: {
                Text("Cleanup and commands")
            } footer: {
                Text(textFooter)
            }

            if text != .local {
                Section {
                    Picker("Service", selection: $recapChoice) {
                        Text("Same as cleanup").tag("")
                        ForEach(TextService.allCases.filter { $0 != .local }) { Text($0.name).tag($0.rawValue) }
                    }
                    .onChange(of: recapChoice) { SyncedStyle.push(Prefs.Key.recapService) }
                    if recap != text, recap.account != speech.account, recap.account != text.account {
                        ServiceKeyField(recap).id(recap.rawValue)
                    }
                } header: {
                    Text("Recaps, names and Ask")
                } footer: {
                    Text(recap == text ? "The same service as cleanup. Pick another to use its key here, say Claude on your Anthropic credit."
                         : recap.key == nil ? "Until \(recap.name) has a key, \(text.name) does these." : "When \(recap.name) fails, \(text.name) takes over.")
                }
            }

            if speech != .local || text != .local {
                Section {
                    if speech != .local {
                        LabeledContent("Speech") {
                            ModelField(key: speech.modelKey, placeholder: speech.defaultModel.isEmpty ? "Default" : speech.defaultModel)
                        }
                        .id(speech.modelKey)
                    }
                    if text != .local {
                        LabeledContent("Cleanup") {
                            ModelField(key: text.modelKey(.fast), placeholder: text.defaultModel(.fast))
                        }
                        .id(text.modelKey(.fast))
                        LabeledContent("Recaps") {
                            ModelField(key: recap.modelKey(.main), placeholder: recap.defaultModel(.main))
                        }
                        .id(recap.modelKey(.main))
                    }
                } header: {
                    Text("Models")
                } footer: {
                    Text("Empty means the service's own default, shown in grey.")
                }
            }

            Section {
            } footer: {
                Text("Keys stay in iCloud Keychain, end-to-end encrypted, and work on your Mac too. Lapis has no server of its own: your audio and text go only to the services above.")
            }
        }
        .navigationTitle("Services")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var speechFooter: String {
        let parakeet = models.state(.parakeet) == .ready
        if speech == .local {
            return parakeet ? "Parakeet transcribes on this iPhone: the audio never leaves." : "Apple's speech on this iPhone, one language at a time. Download Parakeet in Settings for better notes."
        }
        let first = parakeet ? "Parakeet on this iPhone first, then " : ""
        let fallback = speech != .groq && speech.key == nil ? " Until it has a key, Groq is used." : ""
        return "\(first)\(speech.name). \(speech.blurb)\(fallback)"
    }

    private var textFooter: String {
        if text == .local { return "Apple Intelligence on this iPhone. Nothing leaves it: no names fixed after a call, no Ask." }
        let fallback = text != .groq && text.key == nil ? " Until it has a key, Groq is used." : ""
        return "\(text.blurb) When it fails, Groq takes over.\(fallback)"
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
