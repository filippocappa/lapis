import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The meeting being recorded, in a small panel above every window (Settings → Meetings → Floating panel):
/// who's talking and their newest words, and under them, a click or ⌥⌘N away, your notes. So you can type a note
/// without leaving Zoom. It stays where you drag it; × hides it until ⌥⌘N, Esc gives the keyboard back.
final class MeetingFloatPanel: NSPanel {
    static let width: CGFloat = 440
    private static let topLeftKey = "meetingFloatTopLeft"

    private let model = MeetingFloatModel()
    private var shortcut: GlobalShortcut?
    /// Moved by us, not dragged: not a place to remember.
    private var moving = false

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 56),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        animationBehavior = .none
        let host = NSHostingView(rootView: MeetingFloatView(
            controller: .shared, model: model,
            resized: { [weak self] in self?.fit($0) },
            hide: { [weak self] in self?.orderOut(nil) },
            giveBack: { [weak self] in self?.giveBackKeyboard() }))
        host.sizingOptions = []
        contentView = host
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: self, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.moving else { return }
                UserDefaults.standard.set(NSStringFromPoint(NSPoint(x: self.frame.minX, y: self.frame.maxY)), forKey: Self.topLeftKey)
            }
        }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { giveBackKeyboard() }

    /// Notes started or stopped.
    func update(recording: Bool) {
        if recording, Prefs.meetingFloat {
            model.open = false
            place()
            orderFrontRegardless()
            if shortcut == nil {
                shortcut = GlobalShortcut(key: kVK_ANSI_N, modifiers: cmdKey | optionKey) { [weak self] in self?.summon() }
            }
        } else if !recording {
            orderOut(nil)
            shortcut?.unregister()
            shortcut = nil
        }
    }

    #if DEBUG
    /// -demoFloat line|open: the panel without a meeting, for a screenshot.
    func demo(open: Bool) {
        MeetingController.shared.typed = "annuale 89€?\ntrial 14gg\nKowalczyk: max 20%"
        model.open = open
        place()
        orderFrontRegardless()
    }
    #endif

    /// ⌥⌘N: the panel, open on your notes, ready to type. Again: back to the call.
    private func summon() {
        if isKeyWindow, model.open { giveBackKeyboard(); return }
        if !isVisible { orderFrontRegardless() }
        model.open = true
        makeKey()
        model.focus += 1
    }

    /// The keyboard goes back to the app you were in (the panel never made Verbatim the active app).
    private func giveBackKeyboard() {
        guard isKeyWindow else { return }
        orderOut(nil)
        orderFrontRegardless()
    }

    /// Grows and shrinks from its top edge, so the line you're reading stays put.
    private func fit(_ size: CGSize) {
        let size = CGSize(width: ceil(size.width), height: ceil(size.height))
        guard size != frame.size, size.height > 0 else { return }
        moving = true
        defer { moving = false }
        setFrame(NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height), display: true)
    }

    /// Where you last left it, if that's still on a screen; otherwise the top left corner of the screen with the mouse.
    private func place() {
        moving = true
        defer { moving = false }
        let saved = UserDefaults.standard.string(forKey: Self.topLeftKey).map(NSPointFromString)
        if let saved, NSScreen.screens.contains(where: { $0.visibleFrame.insetBy(dx: -1, dy: -1).contains(NSPoint(x: saved.x + 20, y: saved.y - 20)) }) {
            setFrameTopLeftPoint(saved)
            return
        }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let vf = screen?.visibleFrame else { return }
        // Top left: notifications come in at the top right, and the call's pill and the notch are in the middle.
        setFrameTopLeftPoint(NSPoint(x: vf.minX + 16, y: vf.maxY - 12))
    }
}

@Observable
final class MeetingFloatModel {
    /// Your notes are showing under the live line.
    var open = false
    /// Bumped to put the cursor in the notes.
    var focus = 0
}

private struct MeetingFloatView: View {
    @Bindable var controller: MeetingController
    let model: MeetingFloatModel
    let resized: (CGSize) -> Void
    let hide: () -> Void
    let giveBack: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                LiveNowLine(controller: controller)
                Button {
                    model.open.toggle()
                    if model.open { model.focus += 1 } else { giveBack() }
                } label: {
                    Image(systemName: controller.typed.isEmpty ? "pencil.line" : "note.text")
                        .foregroundStyle(model.open ? Color.accentColor : .secondary)
                }
                .buttonStyle(.plain)
                .help(model.open ? "Hide your notes (Esc)" : "Your notes (⌥⌘N)")
                .accessibilityLabel(model.open ? "Hide your notes" : "Your notes")
                Button(action: hide) {
                    Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Hide until ⌥⌘N")
                .accessibilityLabel("Hide the panel")
            }
            if model.open {
                TypedNotesField(text: $controller.typed, focused: $focused)
                    .padding(.top, 2)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(width: MeetingFloatPanel.width)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { resized($0) }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: model.focus) { focused = true }
        .onWindowVisible { controller.liveShown("panel", $0) }
    }
}

/// Who's talking now and their newest words, two lines at most: a red dot, the name in their colour, the words.
struct LiveNowLine: View {
    let controller: MeetingController

    var body: some View {
        let mine = controller.mineLive, theirs = controller.theirsLive
        let now = theirs.on
            ? LiveBlocks(mine: Array(mine.blocks.suffix(1)), theirs: Array(theirs.blocks.suffix(1))).turns.last
            : LiveBlocks(Array(mine.blocks.suffix(1))).turns.last
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(.red).frame(width: 7, height: 7)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            Text(now?.who ?? "Live")
                .font(.callout.weight(.semibold))
                .foregroundStyle(now?.who == nil ? Color.primary : now!.color)
                .fixedSize()
            Text(now?.text ?? "Listening…")
                .foregroundStyle(now == nil ? .tertiary : .primary)
                .lineLimit(2)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentTransition(.identity)
        }
    }
}

/// Where you type your notes during a meeting: as tall as what's typed, two to six lines, then it scrolls.
struct TypedNotesField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding

    var body: some View {
        let lines = min(max(text.components(separatedBy: "\n").count, 2), 6)
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text("Your notes. Type what matters, the recap fills in the rest.")
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 5)
                    .allowsHitTesting(false)
            }
            TextEditor(text: $text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .focused(focused)
                .accessibilityLabel("Your notes")
        }
        .frame(height: CGFloat(lines) * 17)
    }
}

/// A shortcut that works in any app and doesn't reach it (a key-down monitor can't keep a key from the app in
/// front). Registered until `unregister()`.
final class GlobalShortcut {
    private var ref: EventHotKeyRef?
    private let id: UInt32
    private static var actions: [UInt32: () -> Void] = [:]
    private static var lastID: UInt32 = 0
    private static var handler: EventHandlerRef?

    init(key: Int, modifiers: Int, action: @escaping () -> Void) {
        Self.installHandler()
        Self.lastID += 1
        id = Self.lastID
        Self.actions[id] = action
        RegisterEventHotKey(UInt32(key), UInt32(modifiers), EventHotKeyID(signature: OSType(0x5642_5442), id: id),
                            GetApplicationEventTarget(), 0, &ref)
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        Self.actions[id] = nil
    }

    private static func installHandler() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var key = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &key)
            let id = key.id
            DispatchQueue.main.async { MainActor.assumeIsolated { GlobalShortcut.actions[id]?() } }
            return noErr
        }, 1, &spec, nil, &handler)
    }
}
