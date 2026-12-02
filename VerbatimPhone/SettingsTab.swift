import SwiftUI

/// What's synced, and the lock.
struct SettingsTab: View {
    @AppStorage("lockWithFaceID") private var lock = false
    @State private var inCloud = MeetingNotes.inCloud
    @State private var groq = Keychain.groqKey != nil
    @State private var claude = Keychain.claudeKey != nil

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Row(symbol: inCloud ? "icloud" : "icloud.slash", title: "Meetings",
                        detail: inCloud ? "The Verbatim folder in iCloud Drive, also in Files." : "Sign in to iCloud in Settings to see your Mac's notes.")
                    Row(symbol: "clock.arrow.circlepath", title: "History, Dictionary and snippets",
                        detail: "Your private iCloud database. Changes on the Mac arrive in a few seconds.")
                } header: { Text("iCloud") }

                Section {
                    Row(symbol: groq ? "checkmark.circle.fill" : "key", title: "Groq",
                        detail: groq ? "From iCloud Keychain." : "Add it on your Mac in Settings → Speech; it comes over by itself.")
                    Row(symbol: claude ? "checkmark.circle.fill" : "key", title: "Anthropic",
                        detail: claude ? "From iCloud Keychain." : "Optional. Add it on your Mac in Settings → Meetings.")
                } header: { Text("Keys") }

                Section {
                    Toggle("Lock with Face ID", isOn: $lock)
                } footer: {
                    Text("Asks for Face ID or your passcode each time you open Verbatim.")
                }

                Section {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                }
            }
            .navigationTitle("Settings")
            .onReceive(NotificationCenter.default.publisher(for: MeetingNotes.folderChanged)) { _ in inCloud = MeetingNotes.inCloud }
            .onAppear {
                groq = Keychain.groqKey != nil
                claude = Keychain.claudeKey != nil
            }
        }
    }
}

private struct Row: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: symbol)
        }
    }
}
