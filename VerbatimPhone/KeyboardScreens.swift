import SwiftUI
import UIKit

/// Shown when the keyboard's mic opened the app: it's already listening, and says how to get back to where
/// you were typing (iOS puts "◀ the app" at the top left; an app can't go back by itself).
struct KeyboardBounce: View {
    let mic: KeyboardMic

    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(.background).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: "arrow.up.left")
                    .font(.system(size: 28, weight: .semibold))
                Text("Go back to keep talking")
                    .font(.title2.weight(.semibold))
                Text("Tap ◀ at the top left. Then tap ✓ on the keyboard when you're done, and the text goes in where you were typing.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)

            VStack(spacing: 18) {
                Spacer()
                Level(mic: mic)
                Text(mic.state == .listening ? "Listening" : mic.state == .writing ? "Writing…" : "Mic ready")
                    .font(.headline)
                Text("For five minutes after each dictation the mic stays ready, so the keyboard won't need to open Verbatim again.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
                Spacer()
                if mic.state == .listening {
                    Button("Cancel", role: .cancel) { mic.cancel() }
                        .buttonStyle(.glass)
                        .controlSize(.large)
                } else {
                    Button("Close") { mic.showBack = false }
                        .buttonStyle(.glass)
                        .controlSize(.large)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 24)
        }
    }

    /// A circle that grows with your voice.
    private struct Level: View {
        let mic: KeyboardMic

        var body: some View {
            TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                let l = mic.state == .listening ? CGFloat(mic.level) : 0
                ZStack {
                    Circle().fill(.red.opacity(0.15)).frame(width: 96 + l * 60, height: 96 + l * 60)
                    Circle().fill(mic.state == .listening ? Color.red : Color.secondary).frame(width: 84, height: 84)
                    Image(systemName: "mic.fill").font(.system(size: 32, weight: .semibold)).foregroundStyle(.white)
                }
                .frame(width: 160, height: 160)
                .animation(.easeOut(duration: 0.1), value: l)
            }
        }
    }
}

/// Settings → Keyboard: how to add it, why it asks for Full Access, and the mic it keeps ready.
struct KeyboardPage: View {
    @State private var mic = KeyboardMic.shared
    @State private var editByVoice = KeyLink.editByVoice

    var body: some View {
        Form {
            Section {
                Step(number: 1, text: "Open Verbatim in the Settings app")
                Step(number: 2, text: "Keyboards → turn on Verbatim")
                Step(number: 3, text: "Turn on Allow Full Access")
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            } header: {
                Text("Add the keyboard")
            } footer: {
                Text("The keyboard is in beta: new, and still rough in places.\n\nFull Access lets the keyboard and the app hand your words to each other. The keyboard sends nothing anywhere by itself and keeps nothing you type.")
            }

            Section {
                Label("Tap the mic. Verbatim opens and starts listening.", systemImage: "mic")
                Label("Go back with ◀ at the top left and keep talking.", systemImage: "arrow.uturn.backward")
                Label("Tap ✓: the text goes in where you're typing. Got a word wrong? Tap it above the mic and pick the right one, or say it again. The letters are behind the keyboard button.", systemImage: "text.cursor")
            } header: {
                Text("How it works")
            } footer: {
                Text("iOS doesn't let a keyboard use the microphone, so Verbatim listens for it. For five minutes after each dictation the mic stays ready, and a tap on the keyboard listens straight away; the orange dot shows meanwhile. Say \"send\" at the end to press Return.")
            }

            Section {
                Toggle("Edit by Voice (Alpha)", isOn: $editByVoice)
                    .onChange(of: editByVoice) { KeyLink.editByVoice = editByVoice }
            } footer: {
                Text("A wand next to your last dictation: tap it and say what to change, like \"more formal\", \"in English\" or \"drop the last sentence\". The new text takes its place, and Undo puts back what it was. Uses your text service (Groq, Claude…), so it needs the internet.")
            }

            if mic.state != .off {
                Section {
                    LabeledContent("Microphone") {
                        if let until = mic.warmUntil, mic.state == .ready {
                            Text("Ready until \(until, style: .time)")
                        } else {
                            Text(mic.state == .listening ? "Listening" : "Writing")
                        }
                    }
                    Button("Turn Off Now", role: .destructive) { mic.close() }
                }
            }
        }
        .navigationTitle("Keyboard")
        .navigationBarTitleDisplayMode(.inline)
    }

    private struct Step: View {
        let number: Int
        let text: String

        var body: some View {
            HStack(spacing: 12) {
                Text("\(number)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(.gray.gradient, in: .circle)
                Text(text)
            }
        }
    }
}
