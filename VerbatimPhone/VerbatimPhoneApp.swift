import AVFoundation
import SwiftData
import SwiftUI

/// Verbatim on the iPhone: the Mac's History, Meetings and Stats, kept in step through iCloud.
@main
struct VerbatimPhoneApp: App {
    init() {
        Prefs.registerDefaults()
        MeetingNotes.connectCloud()
        CloudFiles.shared.start()
        SyncedStyle.start()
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
    }
}
