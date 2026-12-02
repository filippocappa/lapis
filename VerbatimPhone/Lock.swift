import LocalAuthentication
import SwiftUI

/// Off unless turned on in Settings. Face ID (or the passcode) before anything shows, and again each time the app comes back from the background.
struct Lock: ViewModifier {
    @AppStorage("lockWithFaceID") private var enabled = false
    @Environment(\.scenePhase) private var phase
    @State private var locked = UserDefaults.standard.object(forKey: "lockWithFaceID") as? Bool ?? false
    @State private var asking = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if locked {
                    ZStack {
                        Rectangle().fill(.background)
                        VStack(spacing: 16) {
                            Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.secondary)
                            Text("Verbatim is locked").font(.headline)
                            Button("Unlock") { unlock() }
                                .buttonStyle(.glassProminent)
                        }
                    }
                    .ignoresSafeArea()
                }
            }
            .onChange(of: phase, initial: true) { _, new in
                switch new {
                case .background: if enabled { locked = true }
                case .active: if locked { unlock() }
                default: break
                }
            }
            .onChange(of: enabled) { _, on in if !on { locked = false } }
    }

    private func unlock() {
        guard enabled else { locked = false; return }
        guard !asking else { return }
        let context = LAContext()
        var error: NSError?
        // Without Face ID or a passcode there's nothing to ask for.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { locked = false; return }
        asking = true
        Task {
            let ok = (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock your dictations and meetings")) ?? false
            asking = false
            if ok { locked = false }
        }
    }
}

extension View {
    func lockable() -> some View { modifier(Lock()) }
}
