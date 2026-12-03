import AVFoundation
import SwiftData
import SwiftUI

/// Verbatim on the iPhone: the Mac's History, Meetings and Stats, kept in step through iCloud.
@main
struct VerbatimPhoneApp: App {
    init() {
        Prefs.registerDefaults()
        // On the iPhone a meeting is in a room: the Calendar event and where you are name it.
        UserDefaults.standard.register(defaults: [Prefs.Key.meetingCalendar: true, Prefs.Key.meetingLocation: true])
        // A recording cut off when the app was closed is kept, for Meetings to offer its notes.
        PhoneMeeting.shared.findCutOff()
        PhoneMeeting.endStaleActivities()
        MeetingNotes.connectCloud()
        CloudFiles.shared.start()
        SyncedStyle.start()
        KeyboardMic.shared.setUp()
        // A meeting's recording plays with the ring switch on silent, like any audio app.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(Store.container)
    }
}

struct RootView: View {
    @State private var tab = Self.firstTab
    @State private var keyboard = KeyboardMic.shared
    @State private var keyboardSetup = false
    @Environment(\.scenePhase) private var scenePhase

    enum Tabs: String { case history, meetings, stats, settings }

    /// -tab stats (debug builds): opens on that tab, for checking a page from the Mac.
    private static var firstTab: Tabs {
        #if DEBUG
        if let t = UserDefaults.standard.string(forKey: "tab").flatMap(Tabs.init(rawValue:)) { return t }
        #endif
        return .meetings
    }

    var body: some View {
        TabView(selection: $tab) {
            Tab("Meetings", systemImage: "person.2.wave.2", value: .meetings) { MeetingsTab() }
            Tab("History", systemImage: "clock.arrow.circlepath", value: .history) { HistoryTab() }
            Tab("Stats", systemImage: "chart.bar.xaxis", value: .stats) { StatsTab() }
            Tab("Settings", systemImage: "gearshape", value: .settings) { SettingsTab() }
        }
        .lockable()
        #if DEBUG
        // -keyboardPreview ready|words|fix|listening|off|letters|numbers|accents: the keyboard drawn at the bottom, for a screenshot.
        .overlay(alignment: .bottom) {
            if let page = UserDefaults.standard.string(forKey: "keyboardPreview") {
                let model = KeyboardModel.preview(page)
                KeyboardView(model: model)
                    .frame(height: model.typing ? KeyboardViewController.lettersHeight : KeyboardViewController.voiceHeight)
                    // The keyboard's own grey, not a material: a material dims what's drawn on it.
                    .background(Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.17, alpha: 1) : UIColor(red: 0.82, green: 0.83, blue: 0.86, alpha: 1) }))
            }
        }
        #endif
        // Opened from the keyboard: listening, and how to get back to where you were typing.
        .overlay {
            if keyboard.showBack { KeyboardBounce(mic: keyboard).transition(.opacity) }
        }
        .sheet(isPresented: $keyboardSetup) {
            NavigationStack { KeyboardPage() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { keyboard.showBack = false }
        }
        .onOpenURL { url in
            // verbatim://keyboard?start=1 from the keyboard's mic; ?setup=1 when it has no Full Access yet.
            if url.scheme == "verbatim", url.host() == "keyboard" {
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                if query.contains(where: { $0.name == "setup" }) {
                    keyboardSetup = true
                } else {
                    Task { await keyboard.open(start: query.contains { $0.name == "start" }) }
                }
                return
            }
            // A voice memo or a recording shared to Verbatim, or opened with it from Files.
            guard url.isFileURL else { return }
            tab = .meetings
            MeetingImport.shared.add([url])
        }
    }
}
