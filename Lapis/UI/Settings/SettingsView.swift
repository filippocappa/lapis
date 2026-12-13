import ServiceManagement
import SwiftUI

/// The ⌘, window: a sidebar like the main window's, with the pages on the right. General is the app itself,
/// Shortcuts the keys, Dictation and Meetings how each behaves, Services every key and model in one place.
struct SettingsView: View {
    enum Section: String, CaseIterable, Identifiable {
        case general, shortcuts, dictation, meetings, services
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .shortcuts: "keyboard"
            case .dictation: "mic"
            case .meetings: "video"
            case .services: "cloud"
            }
        }

        /// Also the pages' old names, for `-settingsTab`.
        nonisolated init?(named name: String) {
            switch name {
            case "speech": self = .services
            case "permissions": self = .general
            default: self.init(rawValue: name)
            }
        }
    }

    // `-settingsTab speech` opens on a given page, `-settingsHeight 1800` makes the window tall (handy for screenshots).
    #if DEBUG
    static let height = max(540, UserDefaults.standard.double(forKey: "settingsHeight"))
    #else
    static let height = 540.0
    #endif
    @State private var section = UserDefaults.standard.string(forKey: "settingsTab").flatMap { Section(named: $0) } ?? .general

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { Optional(section) }, set: { if let s = $0 { section = s } })) {
                ForEach(Section.allCases) { s in
                    Label(s.title, systemImage: s.symbol).tag(s)
                }
            }
            .navigationSplitViewColumnWidth(190)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch section {
                case .general: GeneralSettings()
                case .shortcuts: ShortcutsSettings()
                case .dictation: DictationSettings()
                case .meetings: MeetingSettings()
                case .services: ServicesSettings()
                }
            }
            .navigationTitle(section.title)
        }
        // 16:9, like a small version of the main window. Every page scrolls inside it, so it never resizes.
        .frame(width: 960, height: Self.height)
    }
}

// MARK: - Building blocks

/// A titled tile of rows with hairlines between them.
private struct SettingsGroup<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 4)
            }
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(rows.indices, id: \.self) { i in
                        if i > 0 { Divider().padding(.leading, 54) }
                        rows[i]
                    }
                }
            }
            .background(.fill.quinary, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator.opacity(0.6), lineWidth: 0.5))
            if let footer {
                Text(footer).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }
}

private struct SettingsRow<Trailing: View>: View {
    let symbol: String
    let title: String
    var detail: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
                .background(.fill.tertiary, in: .rect(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

private struct SettingsPage<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) { content }
                .padding(.horizontal, 32)
                .padding(.vertical, 24)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
    }
}

private struct Switch: View {
    @Binding var isOn: Bool
    var body: some View {
        Toggle("", isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @AppStorage(Prefs.Key.pillPlace) private var place = "pill"
    @AppStorage(Prefs.Key.typingWPM) private var typingWPM = 40
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var backupStatus: String?

    var body: some View {
        SettingsPage {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(AppInfo.name).font(.title2.weight(.semibold))
                    EngineStatus()
                }
                Spacer()
                Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Where it shows").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 4)
                PlacePicker(place: $place)
            }

            PermissionsGroup()

            SettingsGroup(title: "Mac", footer: "Your typing speed is used for “time saved” and “faster than typing”.") {
                SettingsRow(symbol: "power", title: "Open at login") {
                    Switch(isOn: $openAtLogin)
                        .onChange(of: openAtLogin) { _, on in
                            do {
                                if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            } catch {
                                openAtLogin = SMAppService.mainApp.status == .enabled
                            }
                        }
                }
                SettingsRow(symbol: "keyboard", title: "Your typing speed") {
                    HStack(spacing: 6) {
                        Text("\(typingWPM) wpm").monospacedDigit().foregroundStyle(.secondary)
                        Stepper("", value: $typingWPM, in: 10...150, step: 5).labelsHidden()
                    }
                }
            }

            SettingsGroup(title: "Backup",
                          footer: backupStatus ?? "Meetings, history, Dictionary, snippets, styles and commands in one zip file. Your API keys aren't in it. Restoring adds what's missing and deletes nothing.") {
                SettingsRow(symbol: "archivebox", title: "Back up everything") {
                    Button("Back Up…", action: backUp)
                }
                SettingsRow(symbol: "arrow.counterclockwise", title: "Restore from a backup") {
                    Button("Restore…", action: restore)
                }
            }
        }
    }
}

extension GeneralSettings {
    fileprivate func backUp() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = Backup.suggestedName
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let c = try Backup.make(to: url)
            backupStatus = "Saved \(c.text) to \(url.lastPathComponent)."
        } catch {
            backupStatus = "The backup failed: \(error.localizedDescription)"
        }
    }

    fileprivate func restore() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let alert = NSAlert()
        alert.messageText = "Restore from \(url.lastPathComponent)?"
        alert.informativeText = "Meetings, dictations, Dictionary words and snippets that aren't here yet are added. Nothing is deleted. Your settings, styles and commands go back to how they were in the backup."
        alert.addButton(withTitle: "Restore")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            let c = try Backup.restore(from: url)
            backupStatus = "Restored. Added \(c.text)."
        } catch {
            backupStatus = "The restore failed: \(error.localizedDescription)"
        }
    }
}

// MARK: - Shortcuts

/// Which key starts what. Each is a key tapped twice; picking one another shortcut has swaps the two.
private struct ShortcutsSettings: View {
    // Read so the page redraws when a key changes; the keys themselves come from Shortcut.
    @AppStorage(Shortcut.dictate.prefKey) private var dictateKey = Shortcut.dictate.standard.rawValue
    @AppStorage(Shortcut.command.prefKey) private var commandKey = Shortcut.command.standard.rawValue
    @AppStorage(Shortcut.translate.prefKey) private var translateKey = Shortcut.translate.standard.rawValue

    var body: some View {
        let _ = (dictateKey, commandKey, translateKey)
        SettingsPage {
            SettingsGroup(title: "Tap twice to start", footer: footer) {
                row(.dictate, symbol: "mic", detail: "Talk, then tap the key once to stop and paste.")
                row(.command, symbol: "command", detail: "Rewrite what's selected, open and search, “brief me”, or ask about what's on screen.")
                row(.translate, symbol: "globe", detail: "Say it in Italian and it's pasted in English, or the other way round.")
            }

            SettingsGroup(title: "Other keys") {
                SettingsRow(symbol: "xmark", title: "Throw it away", detail: "Twice, while it listens or writes. Once does nothing, so a stray Esc never loses a take.") {
                    KeyCaps(keys: ["esc", "esc"])
                }
                SettingsRow(symbol: "square.and.pencil", title: "A note during a call",
                            detail: "Opens the floating panel's notes without leaving the call. Esc goes back to it.") {
                    KeyCaps(keys: ["⌥", "⌘", "N"])
                }
                SettingsRow(symbol: "macwindow", title: "Dictate from \(AppInfo.name)'s window",
                            detail: "When its window is in front. Also in the File menu.") {
                    KeyCaps(keys: ["⇧", "⌘", "D"])
                }
            }
        }
    }

    private func row(_ s: Shortcut, symbol: String, detail: String) -> some View {
        SettingsRow(symbol: symbol, title: s.title, detail: detail) {
            HStack(spacing: 10) {
                KeyCaps(keys: s.caps)
                Picker("", selection: Binding(get: { s.key }, set: { s.set($0) })) {
                    ForEach(ShortcutKey.allCases) { k in
                        if k == .off { Divider() }
                        Text(k.name).tag(k)
                    }
                }
                .labelsHidden()
                .frame(width: 170)
            }
        }
    }

    private var footer: String {
        let fn = Shortcut.allCases.contains { $0.key == .fn }
            ? " With fn, set “Press 🌐 key to” to “Do Nothing” in System Settings → Keyboard, or macOS answers it too." : ""
        return "Two quick taps start it. Only the right-hand ⌘ ⌥ ⇧ ⌃ count, so ⌘C and other shortcuts never do. A key another shortcut has swaps with it.\(fn)"
    }
}

// MARK: - Dictation

private struct DictationSettings: View {
    @AppStorage(Prefs.Key.language) private var language = "auto"
    @AppStorage(Prefs.Key.offlineLanguage) private var offlineLanguage = "en"
    @AppStorage(Prefs.Key.microphone) private var microphone = Microphone.automatic
    @AppStorage(Prefs.Key.liveWords) private var liveWords = false
    @AppStorage(Prefs.Key.sounds) private var sounds = true
    @AppStorage(Prefs.Key.keepOnClipboard) private var keepOnClipboard = true
    @AppStorage(Prefs.Key.learnFromCorrections) private var learn = true
    @AppStorage(Prefs.Key.spokenSend) private var spokenSend = true
    @State private var models = LocalModels.shared
    @State private var inputs = Microphone.inputs()

    var body: some View {
        SettingsPage {
            SettingsGroup(title: "Microphone",
                          footer: "Automatic uses your Mac's microphone when AirPods or another Bluetooth headset is connected, so your music doesn't cut out.") {
                SettingsRow(symbol: "mic", title: "Record from") {
                    Picker("", selection: $microphone) {
                        Text("Automatic").tag(Microphone.automatic)
                        Divider()
                        ForEach(inputs) { d in
                            Text(d.isBluetooth ? "\(d.name) (cuts your audio)" : d.name).tag(d.uid)
                        }
                        if microphone != Microphone.automatic, !inputs.contains(where: { $0.uid == microphone }) {
                            Text("Not connected").tag(microphone)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .onAppear { inputs = Microphone.inputs() }
                }
                SettingsRow(symbol: "speaker.wave.2", title: "Sounds", detail: "A short sound when it starts and stops.") {
                    Switch(isOn: $sounds)
                }
            }

            SettingsGroup(title: "Languages") {
                SettingsRow(symbol: "globe", title: "You speak") {
                    Picker("", selection: $language) {
                        Text("English and Italian").tag("auto")
                        Text("English").tag("en")
                        Text("Italian").tag("it")
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                if models.active == nil {
                    SettingsRow(symbol: "wifi.slash", title: "Offline, listen for",
                                detail: "Apple's on-device engine takes one language at a time.") {
                        Picker("", selection: $offlineLanguage) {
                            Text("English").tag("en")
                            Text("Italian").tag("it")
                        }
                        .labelsHidden()
                        .fixedSize()
                        .disabled(language != "auto")
                    }
                }
            }

            SettingsGroup(title: "While you talk",
                          footer: "Say “new line”, “new paragraph”, “bullet”, “comma” or “question mark” to format as you talk. In Italian too: “a capo”, “punto elenco”, “virgola”.") {
                SettingsRow(symbol: "text.word.spacing", title: "Show words as you talk",
                            detail: models.state(.parakeet) == .ready
                                ? "Your words appear in a card on the pill as you speak, grey until they settle. Parakeet does it on this Mac; when you stop, the cleaned-up text is pasted as usual."
                                : "Needs Parakeet, on this Mac. Download it in Services.") {
                    Switch(isOn: $liveWords)
                        .disabled(models.state(.parakeet) != .ready)
                }
                SettingsRow(symbol: "return", title: "Say “send” to send",
                            detail: "End with “send” or “invia” and it presses Return after pasting.") {
                    Switch(isOn: $spokenSend)
                }
            }

            SettingsGroup(title: "After it's pasted") {
                SettingsRow(symbol: "doc.on.clipboard", title: "Keep it on the clipboard",
                            detail: "So ⌘V pastes it again. When off, your previous clipboard comes back.") {
                    Switch(isOn: $keepOnClipboard)
                }
                SettingsRow(symbol: "character.book.closed", title: "Learn from my fixes",
                            detail: "Correct a name right after pasting and it goes in your Dictionary.") {
                    Switch(isOn: $learn)
                }
            }
        }
    }
}

// MARK: - Services

private struct ServicesSettings: View {
    @AppStorage(Prefs.Key.speechEngine) private var engine = "groq"
    @AppStorage("speechModel.openrouter") private var openRouterModel = ""
    @AppStorage("speechModel") private var groqModel = ""
    @AppStorage(Prefs.Key.textService) private var textChoice = "groq"
    @AppStorage(Prefs.Key.recapService) private var recapChoice = ""
    @AppStorage(Prefs.Key.localText) private var localText = LocalText.Kind.apple.rawValue
    @State private var models = LocalModels.shared

    var body: some View {
        SettingsPage {
            SettingsGroup(title: "Speech to text", footer: enginesFooter) {
                SettingsRow(symbol: "waveform", title: "Service", detail: speech.blurb) {
                    Picker("", selection: $engine) {
                        ForEach(SpeechService.allCases) { s in
                            if s == .local { Divider() }
                            Text(s == .local ? "Only this Mac" : s.name).tag(s.rawValue)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .onChange(of: engine) { SyncedStyle.push(Prefs.Key.speechEngine) }
                }
                if speech != .local {
                    speechModelRow
                    KeyRow(account: speech.account ?? "", name: speech.name) { ServiceKeyField(speech) }
                        .id(speech.rawValue)
                }
            }

            SettingsGroup(title: "Cleanup and commands", footer: textFooter) {
                SettingsRow(symbol: "sparkles", title: "Service", detail: text.blurb) {
                    Picker("", selection: $textChoice) {
                        ForEach(TextService.allCases) { t in
                            if t == .local { Divider() }
                            Text(t == .local ? "Only this Mac" : t.name).tag(t.rawValue)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .onChange(of: textChoice) { SyncedStyle.push(Prefs.Key.textService) }
                }
                if text != .local {
                    SettingsRow(symbol: "bolt", title: "Model",
                                detail: "Runs after every dictation, so a fast one. Empty is \(text.name)'s pick, in grey.") {
                        ModelField(key: text.modelKey(.fast), placeholder: text.defaultModel(.fast)).id(text.modelKey(.fast))
                    }
                    keyRow(for: text, above: speech != .local && text.account == speech.account ? "speech" : nil)
                }
            }

            if text != .local {
                SettingsGroup(title: "Recaps, names and \(Shortcut.command.twice)", footer: recapFooter) {
                    SettingsRow(symbol: "doc.text", title: "Service",
                                detail: recap == text ? "The same as cleanup. Pick another to use its key here, say Claude on your Anthropic credit."
                                    : recap.blurb) {
                        Picker("", selection: $recapChoice) {
                            Text("Same as cleanup").tag("")
                            Divider()
                            ForEach(TextService.allCases.filter { $0 != .local }) { Text($0.name).tag($0.rawValue) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        .onChange(of: recapChoice) { SyncedStyle.push(Prefs.Key.recapService) }
                    }
                    SettingsRow(symbol: "brain", title: "Model",
                                detail: recap == .groq ? "Meeting recaps and follow-up emails. A different model from cleanup gets its own free allowance."
                                    : recap == .openrouter
                                    ? "A smarter one than for cleanup, and it can be another company's: Claude Sonnet wrote the best recaps in our tests."
                                    : "Runs a few times a day, so a smarter one is worth it.") {
                        ModelField(key: recap.modelKey(.main), placeholder: recap.defaultModel(.main)).id(recap.modelKey(.main))
                    }
                    if recap != text {
                        keyRow(for: recap, above: speech != .local && recap.account == speech.account ? "speech" : recap.account == text.account ? "cleanup" : nil)
                    }
                }
            }

            SettingsGroup(title: "On this Mac",
                          footer: "Free and offline. They step in when you're offline or the service is slow, and do everything with Only this Mac. Meetings go to Parakeet first when it's here.") {
                ForEach(LocalModel.allCases) { LocalModelRow(model: $0) }
                SettingsRow(symbol: "apple.logo", title: "Apple speech", detail: "Built into macOS, nothing to download. One language at a time.") {
                    Text(models.active == nil ? (SpeechService.cloud == nil || engine == "local" ? "In use" : "Backup") : "Last resort")
                        .foregroundStyle(.secondary)
                }
                SettingsRow(symbol: localText == LocalText.Kind.server.rawValue ? "server.rack" : "apple.intelligence",
                            title: "Text on this Mac", detail: localTextDetail) {
                    Picker("", selection: $localText) {
                        ForEach(LocalText.Kind.allCases) { Text($0.name).tag($0.rawValue) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }

            if localText == LocalText.Kind.server.rawValue { LocalServerGroup() }

            if speech == .groq || text == .groq { GroqUsageGroup() }
        }
    }

    private var speech: SpeechService { SpeechService(rawValue: engine) ?? .groq }
    private var text: TextService { TextService(rawValue: textChoice) ?? .groq }
    /// Who writes recaps: its own service when one is picked, or the cleanup one.
    private var recap: TextService {
        TextService(rawValue: recapChoice).flatMap { $0 == .local ? nil : $0 } ?? text
    }

    /// The service's key, or a line saying it's the one entered for speech or cleanup above.
    @ViewBuilder private func keyRow(for service: TextService, above: String?) -> some View {
        if let above {
            SettingsRow(symbol: "key", title: "\(service.name) key", detail: "The same one as for \(above), above.") { EmptyView() }
        } else {
            KeyRow(account: service.account ?? "", name: service.name) { ServiceKeyField(service) }
                .id(service.rawValue)
        }
    }

    /// The model for speech: a menu for Groq and OpenRouter, whose models we've tested, a field for the rest.
    @ViewBuilder private var speechModelRow: some View {
        switch speech {
        case .openrouter:
            SettingsRow(symbol: "dial.medium", title: "Model", detail: openRouterNote) {
                Picker("", selection: $openRouterModel) {
                    Text("\(SpeechService.openRouterModels[0].name) · \(SpeechService.openRouterModels[0].price)").tag("")
                    ForEach(SpeechService.openRouterModels.dropFirst(), id: \.id) { Text("\($0.name) · \($0.price)").tag($0.id) }
                    if !openRouterModel.isEmpty, !SpeechService.openRouterModels.contains(where: { $0.id == openRouterModel }) {
                        Text(openRouterModel).tag(openRouterModel)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
        case .groq:
            SettingsRow(symbol: "dial.medium", title: "Model",
                        detail: groqModel == "whisper-large-v3"
                            ? "Fewer mistakes in Italian than turbo in our tests, a little slower. $0.11 an hour past the free plan."
                            : "The fastest of all in our tests, about half a second. $0.04 an hour past the free plan.") {
                Picker("", selection: $groqModel) {
                    Text("Whisper large v3 turbo").tag("")
                    Text("Whisper large v3").tag("whisper-large-v3")
                    if !groqModel.isEmpty, groqModel != "whisper-large-v3", groqModel != "whisper-large-v3-turbo" {
                        Text(groqModel).tag(groqModel)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
        default:
            SettingsRow(symbol: "dial.medium", title: "Model", detail: "Empty is \(speech.name)'s own, in grey.") {
                ModelField(key: speech.modelKey, placeholder: speech.defaultModel.isEmpty ? "Default" : speech.defaultModel)
                    .id(speech.modelKey)
            }
        }
    }

    /// What the chosen OpenRouter model is good at, under the picker. All of them are paid through the one key.
    private var openRouterNote: String {
        let id = openRouterModel.isEmpty ? SpeechService.openRouterModels[0].id : openRouterModel
        guard let m = SpeechService.openRouterModels.first(where: { $0.id == id }) else {
            return "A model of your choosing, paid through your OpenRouter key."
        }
        return m.note
    }
}

/// An API key: "Saved" and Change when there's one, the field to paste it when there isn't.
private struct KeyRow<Field: View>: View {
    let account: String
    let name: String
    @ViewBuilder var field: Field
    @State private var editing = false
    @State private var saved = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(symbol: "key", title: "\(name) key",
                        detail: saved ? "Saved in iCloud Keychain, so your iPhone has it too." : "Paste it here to use \(name).") {
                if saved {
                    Button(editing ? "Done" : "Change") {
                        editing.toggle()
                        saved = Keychain.key(account) != nil
                    }
                }
            }
            if !saved || editing {
                field
                    .padding(.leading, 54)
                    .padding(.trailing, 12)
                    .padding(.bottom, 12)
            }
        }
        .onAppear { saved = Keychain.key(account) != nil }
    }
}

extension ServicesSettings {
    fileprivate var localTextDetail: String {
        let role = text == .local || Chat.chain(.fast).allSatisfy({ $0.service == .local })
            ? "Cleans up text and writes meeting recaps." : "Cleans up text and writes recaps when \(text.name) is slow or out of reach."
        if localText == LocalText.Kind.server.rawValue {
            return "\(role) A model you run with Ollama, LM Studio or the like, cleaning up like the cloud. Apple Intelligence if it doesn't answer."
        }
        return MacModel.unavailableReason ?? "\(role) Lighter than the cloud: punctuation and filler words, your words stay as they are."
    }

    fileprivate var enginesFooter: String {
        if engine == "local", models.active == nil { return "Download a model above to keep the audio on this Mac. Until then, Groq is used." }
        // Meetings go to Parakeet first, whatever is picked here.
        if engine == "local" { return "The audio never leaves this Mac." }
        let name = speech.name
        let fallback = speech != .groq && speech.key == nil ? " Until it has a key, Groq is used." : ""
        return "\(name) when you're online, the model on this Mac when you're not or \(name) is slow. Models on this Mac work offline and cost nothing.\(fallback)"
    }

    fileprivate var textFooter: String {
        if text == .local { return "Nothing leaves this Mac: no names fixed after a call, no Ask. Commands (\(Shortcut.command.twice)) still use Groq, as nothing here can do them." }
        let fallback = text != .groq && text.key == nil ? " Until it has a key, Groq is used." : ""
        let then = text == .groq ? "the text model on this Mac takes over" : "Groq takes over, then the text model on this Mac"
        return "Cleaning up what you dictate, and commands like “make it shorter”. When \(text.name) fails, \(then).\(fallback)"
    }

    fileprivate var recapFooter: String {
        let fallback = recap != text && recap.key == nil ? " Until \(recap.name) has a key, \(text.name) does these." : ""
        let then = recap != text ? "\(text.name) takes over, then Groq" : recap == .groq ? "the text model on this Mac takes over" : "Groq takes over"
        return "Meeting recaps, names after a call, follow-ups, Ask and \(Shortcut.command.twice) questions about the screen. When \(recap.name) fails, \(then).\(fallback)"
    }
}

/// Where your own model runs and which one, with a check that it answers.
private struct LocalServerGroup: View {
    @AppStorage(Prefs.Key.localServerURL) private var address = ""
    @AppStorage(Prefs.Key.localServerModel) private var model = ""
    @State private var found: [String] = []
    @State private var status = ""
    @State private var checking = false

    var body: some View {
        SettingsGroup(title: "Your own model",
                      footer: "Anything that answers OpenAI's chat API works. With Ollama: install it, run “ollama pull qwen3:8b”, then Check. Nothing is sent anywhere else.") {
            SettingsRow(symbol: "link", title: "Address") {
                TextField("", text: $address, prompt: Text(LocalServer.defaultURL))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 240)
            }
            SettingsRow(symbol: "cpu", title: "Model", detail: status.isEmpty ? nil : status) {
                HStack(spacing: 8) {
                    if found.isEmpty {
                        TextField("", text: $model, prompt: Text("qwen3:8b"))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 160)
                    } else {
                        Picker("", selection: $model) {
                            if !found.contains(model) { Text(model.isEmpty ? "Pick one" : model).tag(model) }
                            ForEach(found, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                        .frame(width: 160)
                    }
                    Button(checking ? "Checking…" : "Check") { Task { await check() } }
                        .disabled(checking)
                }
            }
        }
        .task { await check(quietly: true) }
    }

    private func check(quietly: Bool = false) async {
        guard let url = LocalServer.url else { status = "That address doesn't look right."; return }
        checking = true
        defer { checking = false }
        do {
            found = try await LocalServer.models(at: url)
            if model.isEmpty, let first = found.first { model = first }
            status = found.isEmpty ? "The server answers but has no models. Pull one first." : found.contains(model) ? "Ready." : "The server answers. Pick a model."
        } catch {
            found = []
            if !quietly || !model.isEmpty { status = "No answer at \(url.absoluteString). Is the server running?" }
        }
    }
}

/// One downloadable model: Download, progress, then Use and Delete.
private struct LocalModelRow: View {
    let model: LocalModel
    @State private var models = LocalModels.shared
    @AppStorage(Prefs.Key.localModel) private var chosen = LocalModel.parakeet.rawValue
    @AppStorage(Prefs.Key.speechEngine) private var engine = "groq"
    @State private var confirmDelete = false

    var body: some View {
        SettingsRow(symbol: model == .parakeet ? "bird" : "waveform", title: "\(model.name)  ·  \(model.size)", detail: model.detail) {
            trailing
        }
    }

    @ViewBuilder private var trailing: some View {
        switch models.state(model) {
        case .none:
            Button("Download") { models.download(model) }
        case let .downloading(p):
            HStack(spacing: 8) {
                ProgressView(value: p).frame(width: 90)
                Text(p.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .trailing)
                Button { models.cancel(model) } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help("Stop the download")
            }
        case .preparing:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(model == .whisper ? "Preparing, ~10 min" : "Preparing…").foregroundStyle(.secondary)
            }
            .help(model == .whisper ? "Getting it ready for this Mac's chip. Only the first time, about 10 minutes."
                                    : "Getting it ready for this Mac's chip. Only the first time, under a minute.")
        case .ready:
            HStack(spacing: 10) {
                if models.active == model {
                    Text(engine == "local" || SpeechService.cloud == nil ? "In use" : "Backup").foregroundStyle(.secondary)
                } else {
                    Button("Use") { chosen = model.rawValue }
                }
                Button { confirmDelete = true } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .help("Delete it to free \(model.size)")
                    .confirmationDialog("Delete \(model.name)?", isPresented: $confirmDelete) {
                        Button("Delete", role: .destructive) { Task { await models.delete(model) } }
                    } message: {
                        Text("Frees \(model.size). You can download it again any time.")
                    }
            }
        case let .failed(message):
            HStack(spacing: 8) {
                Text("Didn't download").foregroundStyle(.orange).help(message)
                Button("Try Again") { models.download(model) }
            }
        }
    }
}

// MARK: - Groq usage

/// How much of the free plan's daily allowance is left. The numbers come from Groq with every dictation;
/// opening this checks again if they're more than a few minutes old.
private struct GroqUsageGroup: View {
    @State private var speech = GroqLimits.load(.speech)
    @State private var cleanup = GroqLimits.load(.cleanup)
    @State private var checking = false

    var body: some View {
        SettingsGroup(title: "Groq's free plan today", footer: footer) {
            UsageRow(symbol: "waveform", title: "Transcriptions",
                     detail: "One per dictation (two in English and Italian mode while plenty are left), plus one per early part.", usage: speech)
            UsageRow(symbol: "sparkles", title: "Cleanups and commands",
                     detail: "One per dictation over three words, one or two per command.", usage: cleanup)
            ForEach(resting, id: \.model) { r in
                SettingsRow(symbol: "pause.circle", title: "\(r.model) is resting until \(r.until.formatted(date: .omitted, time: .shortened))",
                            detail: "Groq turned it away for going over a limit. Until then this Mac does its work.") { EmptyView() }
            }
            if let refusal = GroqLimits.lastRefusal, refusal.date.timeIntervalSinceNow > -3600 {
                SettingsRow(symbol: "exclamationmark.triangle", title: "Groq said no \(refusal.date.formatted(.relative(presentation: .named)))",
                            detail: Self.plain(refusal.message)) { EmptyView() }
            }
        }
        .overlay(alignment: .topTrailing) {
            Button(checking ? "Checking…" : "Check Now") { Task { await check() } }
                .buttonStyle(.borderless)
                .font(.caption)
                .disabled(checking || Keychain.groqKey == nil)
        }
        .task {
            let newest = [speech?.checked, cleanup?.checked].compactMap { $0 }.max()
            if newest == nil || newest!.timeIntervalSinceNow < -300 { await check() }
        }
    }

    /// Groq's refusal ("Rate limit reached for model … on tokens per minute (TPM) …") in a few plain words.
    private static func plain(_ message: String) -> String {
        let m = message.lowercased()
        let why = m.contains("per day") ? "that model's allowance for the day ran out"
            : m.contains("per minute") ? "too much in one minute"
            : m.contains("per hour") ? "too much audio in one hour"
            : "over one of its limits"
        return "On the free plan, \(why). This Mac did the work in the meantime."
    }

    /// Models Groq turned away that are still waiting it out.
    private var resting: [(model: String, until: Date)] {
        [Groq.speechModelInUse, Prefs.cleanupModel, Prefs.recapModel].reduce(into: []) { out, m in
            if !out.contains(where: { $0.model == m }), let until = GroqLimits.restingUntil(m) { out.append((m, until)) }
        }
    }

    private var footer: String {
        "Each one you use comes back on its own within 24 hours, not all at midnight. Groq also limits each minute and the hours of audio, without saying how much is left. When it says no, this Mac does the work until Groq is ready again."
    }

    private func check() async {
        guard let key = Keychain.groqKey else { return }
        checking = true
        await GroqLimits.check(key: key)
        speech = GroqLimits.load(.speech)
        cleanup = GroqLimits.load(.cleanup)
        checking = false
    }
}

private struct UsageRow: View {
    let symbol: String
    let title: String
    let detail: String
    let usage: GroqLimits.Usage?

    var body: some View {
        SettingsRow(symbol: symbol, title: title, detail: detail) {
            if let usage {
                let left = usage.left
                let low = Double(left) < Double(usage.limit) * 0.1
                VStack(alignment: .trailing, spacing: 5) {
                    Text("\(left.formatted()) of \(usage.limit.formatted()) left")
                        .monospacedDigit()
                        .foregroundStyle(low ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                    Capsule().fill(.quaternary)
                        .frame(width: 120, height: 4)
                        .overlay(alignment: .leading) {
                            Capsule().fill(low ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                                .frame(width: 120 * CGFloat(left) / CGFloat(max(usage.limit, 1)))
                        }
                    Text(left < usage.limit ? "+1 every \(usage.refillEvery) · full \(usage.fullAt.formatted(.relative(presentation: .named)))"
                                            : "+1 every \(usage.refillEvery) as you use them")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            } else {
                Text("Not checked yet").foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Permissions

/// The two permissions, in General.
private struct PermissionsGroup: View {
    @Environment(DictationController.self) private var controller
    @State private var mic = Permissions.microphone

    var body: some View {
        Group {
            SettingsGroup(title: "\(AppInfo.name) needs", footer: "Nothing is recorded unless you use a shortcut or take notes of a call.") {
                SettingsRow(symbol: "mic", title: "Microphone", detail: "To hear what you say.") {
                    status(mic == .allowed) {
                        if mic == .notAsked {
                            Task { _ = await Permissions.requestMicrophone(); mic = Permissions.microphone }
                        } else {
                            Permissions.openMicrophoneSettings()
                        }
                    }
                }
                SettingsRow(symbol: "accessibility", title: "Accessibility",
                            detail: "To paste, use the shortcuts and notice your fixes.") {
                    status(controller.accessibilityTrusted) { Permissions.requestAccessibility() }
                }
            }
        }
        .onAppear { mic = Permissions.microphone; controller.refreshAccessibility() }
    }

    @ViewBuilder
    private func status(_ allowed: Bool, _ action: @escaping () -> Void) -> some View {
        if allowed {
            Label("Allowed", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.callout)
        } else {
            Button("Allow…", action: action)
        }
    }
}

struct PermissionRow: View {
    let title: String
    let detail: String
    let allowed: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if allowed {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .labelStyle(.titleAndIcon)
            } else {
                Button("Allow…", action: action)
            }
        }
    }
}

struct GroqKeyField: View {
    var body: some View { ServiceKeyField(TextService.groq) }
}

// MARK: - Meetings

private struct MeetingSettings: View {
    @AppStorage(Prefs.Key.meetingCalendar) private var calendar = false
    @AppStorage(Prefs.Key.meetingLocation) private var place = false
    @AppStorage(Prefs.Key.meetingBrief) private var brief = true
    @AppStorage(Prefs.Key.keepRecording) private var keepRecording = true
    @AppStorage(Prefs.Key.meetingFloat) private var float = false
    @State private var placeDenied = false
    @AppStorage(Prefs.Key.meetingOffer) private var offer = true
    @AppStorage(Prefs.Key.meetingAutoStart) private var autoStart = false
    @AppStorage(Prefs.Key.rememberVoices) private var rememberVoices = true
    @State private var models = LocalModels.shared
    @State private var calendarDenied = false
    @State private var voices = VoiceBook.all()
    @State private var inCloud = MeetingNotes.inCloud
    @AppStorage(Prefs.Key.botName) private var botName = ""
    @AppStorage(Prefs.Key.botChat) private var botChat = ""
    @AppStorage(Prefs.Key.botWindow) private var botWindow = false
    @State private var botAccount = ChromeDevTools.signedInAccount()
    @State private var botSignInError: String?

    var body: some View {
        SettingsPage {
            SettingsGroup(title: "Notes",
                          footer: "Each meeting is a Markdown file in your iCloud, so your iPhone has it too.") {
                SettingsRow(symbol: inCloud ? "icloud" : "icloud.slash", title: "Saved in iCloud Drive",
                            detail: inCloud ? "In the \(AppInfo.name) folder." : "iCloud isn't on, so they're on this Mac for now. They move to iCloud when you sign in.") {
                    Button("Show") { NSWorkspace.shared.open(MeetingNotes.folder) }
                }
                SettingsRow(symbol: "waveform", title: "Keep the recording",
                            detail: "The call's audio, in Recordings next to the notes (about 15 MB an hour). Hover a line of the transcript to hear it again.") {
                    Switch(isOn: $keepRecording)
                }
            }

            SettingsGroup(title: "When a call starts") {
                SettingsRow(symbol: "play.circle", title: "Take notes by itself",
                            detail: "Starts as soon as \(AppInfo.name) notices a call. Stop it from the pill or the menu bar. Phone and FaceTime calls are still asked.") {
                    Switch(isOn: $autoStart)
                }
                if !autoStart {
                    SettingsRow(symbol: "bell", title: "Offer to take notes",
                                detail: "Shows Take Notes on the pill when a call starts.") {
                        Switch(isOn: $offer)
                    }
                }
            }

            SettingsGroup(title: "During a meeting") {
                SettingsRow(symbol: "rectangle.on.rectangle", title: "Floating panel",
                            detail: "Who's talking and their newest words, above every window. Click the pencil or press ⌥⌘N to type a note without leaving the call; Esc goes back to it. Drag it where you like.") {
                    Switch(isOn: $float)
                        .onChange(of: float) { _, on in
                            let m = MeetingController.shared
                            if m.isRecording { m.onRecordingChange?(on) }
                        }
                }
            }

            SettingsGroup(title: "Meeting bot",
                          footer: "Send the bot from Meetings, or from a meeting in the menu bar, and it goes to a Google Meet, Zoom or Teams call in your place, from this Mac, in its own Chrome: mic and camera off, it says in the chat that it's taking notes, and leaves when the call ends. Zoom and Teams calls it joins in the browser, as a guest. Needs Google Chrome.") {
                SettingsRow(symbol: "person.crop.circle.badge.checkmark", title: "Google account",
                            detail: botSignInError ?? (botAccount.map { "Signed in as \($0)." }
                                ?? "Meet doesn't let in bots that aren't signed in. Make a free Google account for the bot, named so people know what it is (“Lapis, Filippo's notes”), and sign in once.")) {
                    Button(botAccount == nil ? "Sign In…" : "Change…") {
                        do { try ChromeDevTools.openForSignIn(); botSignInError = nil } catch { botSignInError = error.localizedDescription }
                    }
                }
                .task {
                    // Signing in happens in the bot's Chrome: look again now and then while this page is open.
                    while !Task.isCancelled {
                        botAccount = ChromeDevTools.signedInAccount()
                        try? await Task.sleep(for: .seconds(3))
                    }
                }
                SettingsRow(symbol: "person.text.rectangle", title: "Name",
                            detail: "Its name when it joins without a Google account.") {
                    TextField("", text: $botName, prompt: Text(Prefs.defaultBotName))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 200)
                }
                SettingsRow(symbol: "text.bubble", title: "Says in the chat",
                            detail: "Once it's let in, so everyone knows the call is recorded. Empty: “\(Prefs.defaultBotChat)”") {
                    TextField("", text: $botChat, prompt: Text("Default"))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 200)
                }
                SettingsRow(symbol: "macwindow", title: "Show its window",
                            detail: "Its Chrome window on screen, to watch what it does. Hidden, it's off to the side and muted.") {
                    Switch(isOn: $botWindow)
                }
            }

            SettingsGroup(title: "Before a meeting") {
                SettingsRow(symbol: "clock.arrow.circlepath", title: "What you said last time",
                            detail: calendar ? "5 minutes before a meeting in Calendar, a notification with the last meeting with the same people, and what was left open."
                                : "Needs Names from Calendar, below: 5 minutes before a meeting, what you said last time with the same people.") {
                    Switch(isOn: $brief).disabled(!calendar)
                }
            }

            SettingsGroup(title: "Speech", footer: speechFooter) {
                SettingsRow(symbol: "waveform", title: "Transcribed with",
                            detail: "Parakeet on this Mac comes first when it's there: on calls it heard better than Groq, and the audio never leaves the Mac.") {
                    Text(models.state(.parakeet) == .ready ? "Parakeet" : SpeechService.cloud?.service.name ?? "Apple speech")
                        .foregroundStyle(.secondary)
                }
            }

            SettingsGroup(title: "Names and place",
                          footer: "Names from your Dictionary are always used too, and in Google Meet the names on the video tiles. Turn on captions in Meet and each sentence gets the name of who said it. After the call, names misheard in the transcript are fixed.") {
                SettingsRow(symbol: "calendar", title: "Names from Calendar",
                            detail: calendarDenied ? "Calendar access is off. Turn it on in System Settings → Privacy & Security → Calendars."
                                : "Reads who's invited to the call, so their names are spelled right.") {
                    Switch(isOn: $calendar)
                        .onChange(of: calendar) { _, on in
                            guard on else { return }
                            Task {
                                let ok = await MeetingCalendar.requestAccess()
                                calendarDenied = !ok
                                if !ok { calendar = false }
                            }
                        }
                }
                SettingsRow(symbol: "location", title: "Where you are",
                            detail: placeDenied ? "Location access is off. Turn it on in System Settings → Privacy & Security → Location Services."
                                : "When the Calendar event doesn't say where, the notes keep where this Mac was: “Via Roma 1, Torino”.") {
                    Switch(isOn: $place)
                        .onChange(of: place) { _, on in
                            guard on else { return }
                            Task {
                                let ok = await MeetingPlace.shared.requestAccess()
                                placeDenied = !ok
                                if !ok { place = false }
                            }
                        }
                }
            }

            SettingsGroup(title: "Voices",
                          footer: "When you click a speaker in a transcript and name them, or Meet's captions do, the voice is remembered and named in the next meetings. A voice print is a few numbers, not a recording. It's kept with your notes, in iCloud when they are, so your iPhone knows the same voices.") {
                SettingsRow(symbol: "person.wave.2", title: "Remember voices",
                            detail: voices.isEmpty ? "No voices yet." : "Knows " + ListFormatter.localizedString(byJoining: voices.map(\.name)) + ".") {
                    Switch(isOn: $rememberVoices)
                }
                if !voices.isEmpty {
                    SettingsRow(symbol: "trash", title: "Forget voices") {
                        Menu("Forget") {
                            ForEach(voices) { v in Button(v.name) { VoiceBook.forget(v.name) } }
                            Divider()
                            Button("All Voices") { VoiceBook.forgetAll() }
                        }
                        .fixedSize()
                    }
                }
            }

        }
        .onReceive(NotificationCenter.default.publisher(for: VoiceBook.changed)) { _ in voices = VoiceBook.all() }
        .onReceive(NotificationCenter.default.publisher(for: MeetingNotes.folderChanged)) { _ in inCloud = MeetingNotes.inCloud }
    }

    private var speechFooter: String {
        let cloud = SpeechService.cloud?.service.name ?? "Apple's speech"
        if models.state(.parakeet) == .ready { return "If Parakeet fails on a piece, \(cloud) does it. Change it in Services." }
        return "Download Parakeet in Services for better meeting notes. Until then, \(cloud) does it."
    }
}

// MARK: - Pill or Notch

/// Two small screens, each playing what you'd see: a dictation, then a call offer. Click one to pick it.
private struct PlacePicker: View {
    @Binding var place: String
    /// false: dictating. true: a call just started.
    @State private var call = false

    var body: some View {
        HStack(spacing: 12) {
            card("pill", title: "Pill", detail: "Dictation at the bottom. Calls at the top, clear of the call's buttons.")
            card("notch", title: "Notch", detail: "Everything drops down from the notch, small and black.")
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2.4))
                withAnimation(.spring(duration: 0.45, bounce: 0.22)) { call.toggle() }
            }
        }
    }

    private func card(_ value: String, title: String, detail: String) -> some View {
        let selected = place == value
        return Button { withAnimation(.snappy) { place = value } } label: {
            VStack(alignment: .leading, spacing: 10) {
                MiniScreen(notch: value == "notch", call: call)
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? .primary : .tertiary)
                        .font(.system(size: 14))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.callout.weight(.medium))
                        Text(detail).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(10)
            .background(.fill.quinary, in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .strokeBorder(selected ? AnyShapeStyle(.primary) : AnyShapeStyle(.separator.opacity(0.6)), lineWidth: selected ? 1.5 : 0.5))
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }
}

/// A tiny Mac screen: menu bar, notch, and the pill or island where it would really be.
private struct MiniScreen: View {
    let notch: Bool
    let call: Bool

    private let menuBar: CGFloat = 11

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(white: 0.42), Color(white: 0.22)], startPoint: .top, endPoint: .bottom)
            // Menu bar, and the notch in it.
            Rectangle().fill(.black.opacity(0.28)).frame(height: menuBar)

            if notch {
                island
            } else {
                UnevenRoundedRectangle(bottomLeadingRadius: 4, bottomTrailingRadius: 4).fill(.black)
                    .frame(width: 42, height: menuBar)
                if call {
                    MiniCall().glassEffect(.regular, in: .capsule)
                        .padding(.top, menuBar + 5)
                        .transition(.opacity.combined(with: .scale(0.8, anchor: .top)))
                } else {
                    MiniDictation().glassEffect(.regular, in: .capsule)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 8)
                        .transition(.opacity.combined(with: .scale(0.8, anchor: .bottom)))
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .frame(height: 150)
        .clipShape(.rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.black.opacity(0.25), lineWidth: 0.5))
        .allowsHitTesting(false)
    }

    /// The black island, grown out of the notch.
    private var island: some View {
        ZStack {
            Group {
                if call { MiniCall() } else { MiniDictation() }
            }
            .id(call)
            .transition(.opacity.combined(with: .scale(0.85, anchor: .top)))
        }
        .padding(.top, menuBar)
        .padding(.horizontal, 2)
        .padding(.bottom, 2)
        .frame(minWidth: 42)
        .background(NotchShape(bottomRadius: 9, topRadius: 3).fill(.black))
    }
}

/// The dictation pill, shrunk: record dot, voice bars, time.
private struct MiniDictation: View {
    private let bars: [CGFloat] = [3, 5, 8, 6, 10, 7, 4, 9, 6, 3, 5, 7, 4, 2]

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(.red).frame(width: 4, height: 4)
            HStack(spacing: 1.2) {
                ForEach(bars.indices, id: \.self) { i in
                    Capsule().fill(.white).frame(width: 1.5, height: bars[i])
                }
            }
            Text("0:04").font(.system(size: 6.5)).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.horizontal, 7)
        .frame(height: 17)
    }
}

/// The call offer, shrunk: logo, name, Take Notes.
private struct MiniCall: View {
    var body: some View {
        HStack(spacing: 4) {
            if let logo = ServiceLogos.shared.image("meet.google.com") {
                Image(nsImage: logo).resizable().frame(width: 8, height: 8)
            } else {
                Image(systemName: "video.fill").font(.system(size: 6))
            }
            Text("Google Meet").font(.system(size: 6.5))
            Text("Take Notes").font(.system(size: 5.5, weight: .medium))
                .padding(.horizontal, 4).frame(height: 10)
                .background(.white.opacity(0.18), in: .capsule)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 6)
        .frame(height: 17)
    }
}
