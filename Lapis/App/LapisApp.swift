import SwiftUI
import SwiftData

@main
struct LapisApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let controller: DictationController

    init() {
        FromVerbatim.move()
        Prefs.registerDefaults()
        controller = .shared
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
            if want == .regular { bringToFront() }
        }
    }

    /// An app that turns regular while it's already in front goes to the end of ⌘Tab, as if it were the last one
    /// used. Handing the front to the Dock for a moment and taking it back puts it first, where it belongs.
    private static func bringToFront() {
        guard NSApp.isActive,
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            NSApp.activate()
            return
        }
        dock.activate()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(50))
            _ = NSRunningApplication.current.activate(from: dock, options: [])
            if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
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
        controller.onBrief = { [weak answers] card in answers?.show(brief: card) }
        #if DEBUG
        // -demoAnswer brief|answer "said": the panel, for a screenshot.
        if let d = UserDefaults.standard.string(forKey: "demoAnswer") {
            let said = UserDefaults.standard.string(forKey: "said") ?? "cosa ho domani"
            Task { @MainActor in
                if d == "brief", case let .brief(when, about, italian) = (try? await Commands.parse(said)) ?? .none {
                    answers.show(brief: await MeetingBrief.onRequest(said, when: when, about: about, italian: italian))
                } else {
                    answers.show(question: said, answer: "Domani hai solo una riunione: **Pricing review**, 10:30–11:00, con Sara e Marco.\n- Scrivere il testo per lo sconto annuale\n- Mandare il link Figma dopo la call")
                }
                // -shot <png>: a picture of just the panel, before anything takes the focus from it.
                if let shot = UserDefaults.standard.string(forKey: "shot") {
                    try? await Task.sleep(for: .milliseconds(600))
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    // -shotScreen YES: the whole screen the panel is on, to see where it sits.
                    if UserDefaults.standard.bool(forKey: "shotScreen"), let s = answers.screen,
                       let top = NSScreen.screens.first?.frame.maxY {
                        let f = s.frame
                        p.arguments = ["-x", "-R\(Int(f.minX)),\(Int(top - f.maxY)),\(Int(f.width)),\(Int(f.height))", shot]
                    } else {
                        p.arguments = ["-x", "-o", "-l\(answers.windowNumber)", shot]
                    }
                    try? p.run()
                    p.waitUntilExit()
                    exit(0)
                }
            }
        }
        #endif
        // Meetings live in iCloud Drive. Notes iCloud took off this Mac to save space come back when read,
        // even when the app was started from a process that turned that off (a Terminal, a test run).
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_ON)
        // Find the folder, and again when the iCloud account changes.
        #if DEBUG
        // A screenshot or test run shares the real app's settings: it mustn't pull iCloud's copy over them.
        let trial = ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("-test") || $0.hasPrefix("-shot") || $0.hasPrefix("-demo") }
        if !trial { SyncedStyle.start() }
        #else
        SyncedStyle.start()
        #endif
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
        // The first launch (until set-up is done), or `-intro YES` to see it again.
        if !UserDefaults.standard.bool(forKey: Prefs.Key.didOnboard) || UserDefaults.standard.bool(forKey: "intro") {
            Intro.play()
        }
        controller.start()
        MeetingController.shared.startWatching()
        MeetingBrief.start()
        DockPolicy.start()

        #if DEBUG
        Demo.runIfRequested(controller)
        #endif
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // A click on the Dock icon with Settings (or any window) already open brings those back as they were,
        // Settings still in front; the main window only opens when there's none.
        let open = NSApp.windows.filter { $0.isVisible && !($0 is NSPanel) && $0.styleMask.contains(.titled) && $0.level == .normal }
        if open.isEmpty {
            WindowRouter.show(WindowID.main)
        } else {
            NSApp.activate()
        }
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Set once the quit has been answered, so the timeout and the finished notes don't both answer.
    private var quitAnswered = false

    private func answerQuit(_ sender: NSApplication) {
        guard !quitAnswered else { return }
        quitAnswered = true
        sender.reply(toApplicationShouldTerminate: true)
    }

    /// Quit in the middle of a dictation or a meeting: write what was said first, then quit. A meeting being
    /// recorded is stopped and its notes written (up to 90 s), or they'd stay "Written when the call ends".
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let dictation = DictationController.shared
        let meeting = MeetingController.shared
        let dictating = dictation.phase.isBusy
        let working = meeting.isRecording || meeting.finishing != nil
        guard dictating || working else { return .terminateNow }
        quitAnswered = false
        Task { @MainActor in
            if dictating {
                await dictation.finishBeforeQuit()
                // Let the "pasted" pill show for a moment.
                try? await Task.sleep(for: .milliseconds(600))
            }
            if working {
                let timeout = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(90))
                    if !Task.isCancelled { answerQuit(sender) }
                }
                await meeting.finishBeforeQuit()
                timeout.cancel()
            }
            answerQuit(sender)
        }
        return .terminateLater
    }
}
