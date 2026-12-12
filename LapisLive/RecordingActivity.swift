import ActivityKit
import AppIntents
import Foundation

/// A meeting being recorded on the iPhone, on the Lock Screen and in the Dynamic Island, so it's plain that
/// Lapis is still listening with the app closed. Built into the app and its Live Activity extension both.
nonisolated struct RecordingAttributes: ActivityAttributes {
    nonisolated struct ContentState: Codable, Hashable {
        /// A phone call has the mic.
        var paused = false
        /// Stopped, and writing the notes: the step it's on.
        var writing: String?
        /// The newest thing said, when the phone can follow the words live.
        var line: String?
        /// Counts the app's pushes: nothing shows it, it only makes each one new.
        var beat = 0
    }

    var title: String
    var started: Date
}

/// Stop, from the Lock Screen or the Dynamic Island. Runs in the app, which is still recording.
struct StopRecordingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Recording"
    static let description = IntentDescription("Stops the meeting being recorded and writes its notes.")

    func perform() async throws -> some IntentResult {
        #if LAPIS_APP
        await MainActor.run { PhoneMeeting.shared.stop() }
        #endif
        return .result()
    }
}
