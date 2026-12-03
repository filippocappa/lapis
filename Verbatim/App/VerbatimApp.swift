import SwiftUI
import SwiftData

@main
struct VerbatimApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let controller = DictationController.shared

    init() {
        Prefs.registerDefaults()
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
                .environment(controller)
                .modelContainer(Store.container)
        } label: {
            MenuBarLabel()
                .environment(controller)
        }
        .menuBarExtraStyle(.window)

        Window(AppInfo.name, id: WindowID.main) {
            MainView()
                .environment(controller)
                .modelContainer(Store.container)
        }
        .defaultLaunchBehavior(.suppressed)
        .defaultSize(width: 1080, height: 820)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Start Dictation") { controller.toggleFromUI() }
                    .keyboardShortcut("d", modifiers: [.command, .shift])
            }
        }

        Window("Set Up \(AppInfo.name)", id: WindowID.onboarding) {
            OnboardingView()
                .environment(controller)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(UserDefaults.standard.bool(forKey: Prefs.Key.didOnboard) ? .suppressed : .presented)

        Settings {
            SettingsView()
                .environment(controller)
        }
    }
}

enum WindowID {
    static let main = "main"
    static let onboarding = "onboarding"
}

/// Lets AppKit code (the app delegate, the pill) open SwiftUI windows.
enum WindowRouter {
    static var openWindow: OpenWindowAction?
    static var openSettings: OpenSettingsAction?

    static func show(_ id: String) {
        NSApp.activate()
        if let existing = NSApp.windows.first(where: { $0.identifier?.rawValue == id && $0.isVisible }) {
            existing.makeKeyAndOrderFront(nil)
        } else {
            openWindow?(id: id)
        }
    }
}

/// Shows a Dock icon (and ⌘Tab entry) only while one of the app's windows is open.
enum DockPolicy {
    static func start() {
        let names = [NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification, NSWindow.didChangeOcclusionStateNotification]
        for name in names {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { scheduleUpdate() }
            }
        }
    }

    private static func scheduleUpdate() {
        // willClose fires while the window is still on screen; look again on the next turn.
        Task { @MainActor in
            let hasWindow = NSApp.windows.contains {
                $0.isVisible && !($0 is NSPanel) && $0.styleMask.contains(.titled) && $0.level == .normal
            }
            let want: NSApplication.ActivationPolicy = hasWindow ? .regular : .accessory
            guard NSApp.activationPolicy() != want else { return }
            NSApp.setActivationPolicy(want)
            if want == .regular { NSApp.activate() }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var pill: PillPanel?
    private var notch: NotchPanel?
    private var answers: AnswerPanel?
    private var livePanel: LivePanel?
    private var meetingFloat: MeetingFloatPanel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = DictationController.shared
        let pill = PillPanel(controller: controller)
        self.pill = pill
        let notch = NotchPanel(controller: controller)
        self.notch = notch
        let livePanel = LivePanel(controller: controller)
        self.livePanel = livePanel
        controller.onPhaseChange = { [weak pill, weak notch, weak livePanel] phase in
            pill?.update(for: phase)
            notch?.refresh()
            livePanel?.update(for: phase)
        }
        controller.onMeetingChange = { [weak notch] _ in notch?.refresh() }
        let meetingFloat = MeetingFloatPanel()
        self.meetingFloat = meetingFloat
        MeetingController.shared.onRecordingChange = { [weak meetingFloat] on in meetingFloat?.update(recording: on) }
        #if DEBUG
        if let d = UserDefaults.standard.string(forKey: "demoFloat") { meetingFloat.demo(open: d == "open") }
        #endif
        let answers = AnswerPanel()
        self.answers = answers
        controller.onAnswer = { [weak answers] question, answer in answers?.show(question: question, answer: answer) }
        // Meetings live in iCloud Drive. Notes iCloud took off this Mac to save space come back when read,
        // even when the app was started from a process that turned that off (a Terminal, a test run).
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_ON)
        // Find the folder, and again when the iCloud account changes.
        SyncedStyle.start()
        MeetingNotes.shareMyName()
        MeetingNotes.connectCloud()
        NotificationCenter.default.addObserver(forName: .NSUbiquityIdentityDidChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { MeetingNotes.connectCloud() }
        }
        // Once iCloud is found: the icons of the apps in History and the meetings, for the iPhone to show.
        NotificationCenter.default.addObserver(forName: MeetingNotes.folderChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppIconCache.shareKnownApps() }
        }
        #if DEBUG
        // A test run (-test…) does its job and quits: no shortcuts, no meeting watching, next to the real app.
        if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-test") }) {
            Demo.runIfRequested(controller)
            return
        }
        #endif
        controller.start()
        MeetingController.shared.startWatching()
        MeetingBrief.start()
        DockPolicy.start()

        #if DEBUG
        Demo.runIfRequested(controller)
        #endif
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        WindowRouter.show(WindowID.main)
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Quit in the middle of a dictation: write what was said first, then quit.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let dictation = DictationController.shared
        guard dictation.phase.isBusy else { return .terminateNow }
        Task { @MainActor in
            await dictation.finishBeforeQuit()
            // Let the "pasted" pill show for a moment.
            try? await Task.sleep(for: .milliseconds(600))
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
