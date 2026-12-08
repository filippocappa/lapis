import AppKit
import SwiftUI

extension View {
    /// Tells whether this view's window is on screen: open, not minimized or hidden, not covered by other
    /// windows. False once the view goes away.
    func onWindowVisible(_ changed: @escaping (Bool) -> Void) -> some View {
        background(WindowVisibility(changed: changed))
    }
}

private struct WindowVisibility: NSViewRepresentable {
    let changed: (Bool) -> Void

    func makeNSView(context: Context) -> Probe { Probe(changed: changed) }

    func updateNSView(_ probe: Probe, context: Context) { probe.changed = changed }

    static func dismantleNSView(_ probe: Probe, coordinator: ()) { probe.report(false) }

    final class Probe: NSView {
        var changed: (Bool) -> Void
        private var last: Bool?
        private var observer: NSObjectProtocol?

        init(changed: @escaping (Bool) -> Void) {
            self.changed = changed
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            guard let window else { return report(false) }
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                              object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.check() }
            }
            check()
        }

        private func check() {
            report(window?.occlusionState.contains(.visible) ?? false)
        }

        func report(_ visible: Bool) {
            guard visible != last else { return }
            last = visible
            changed(visible)
        }
    }
}
