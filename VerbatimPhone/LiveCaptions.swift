import AVFoundation
import NaturalLanguage
import Observation
import Speech
import os

/// What's being said in the room, word by word as it's said: Apple's on-device speech, fed the same mic as the
/// recording. Only for the screen; the note's transcript still comes from the pieces, which are better.
/// Needs the language's speech model on the phone: when it isn't there yet it's fetched for next time, and the
/// screen shows the pieces' lines instead.
@MainActor @Observable
final class LiveCaptions {
    /// Finished stretches, oldest first (the last 30).
    private(set) var done: [String] = []
    /// The stretch being said now, which may still change.
    private(set) var current = ""
    /// Whether it's running, so the screen knows to show it rather than the pieces.
    private(set) var on = false

    @ObservationIgnored private var feeder: Feeder?
    @ObservationIgnored private weak var recorder: PhoneRecorder?
    /// The language it's listening for, "it" or "en".
    @ObservationIgnored private(set) var language = ""
    /// Checked once against the first piece's transcript.
    @ObservationIgnored private var checked = false
    @ObservationIgnored private var analyzer: SpeechAnalyzer?
    @ObservationIgnored private var reader: Task<Void, Never>?
    @ObservationIgnored private let log = Logger(subsystem: AppInfo.bundleID, category: "meetings")
    /// Called with each finished stretch, for the Live Activity.
    @ObservationIgnored var onDone: ((String) -> Void)?

    /// Starts listening to `recorder`, if the language's model is on the phone. Returns whether it did.
    @discardableResult
    func start(_ recorder: PhoneRecorder, language: String) async -> Bool {
        stop()
        self.recorder = recorder
        self.language = language
        let wanted = Locale(identifier: language == "it" ? "it-IT" : "en-US")
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) else { return false }
        let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        let status = await AssetInventory.status(forModules: [transcriber])
        guard status == .installed else {
            log.notice("live captions: \(locale.identifier, privacy: .public) model not on the phone (\(String(describing: status), privacy: .public)), fetching it")
            AppleTranscriber.prepare(language)
            return false
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]),
              let feeder = Feeder(to: format)
        else { return false }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        do {
            try await analyzer.start(inputSequence: feeder.stream)
        } catch {
            log.error("live captions didn't start: \(error.localizedDescription, privacy: .public)")
            return false
        }
        self.analyzer = analyzer
        self.feeder = feeder
        done = []
        current = ""
        on = true
        reader = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    guard let self else { return }
                    // Without the full stop it sometimes starts with, left over from the stretch before.
                    let text = String(String(result.text.characters).drop { $0.isPunctuation || $0.isWhitespace })
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    self.log.debug("caption \(result.isFinal ? "final" : "volatile", privacy: .public): \(text, privacy: .public)")
                    if result.isFinal {
                        if !text.isEmpty {
                            self.done = Array((self.done + [text]).suffix(30))
                            self.onDone?(text)
                        }
                        self.current = ""
                    } else {
                        self.current = text
                    }
                }
            } catch {
                self?.log.error("live captions stopped: \(error.localizedDescription, privacy: .public)")
            }
        }
        recorder.listen { buffer in feeder.push(buffer) }
        log.notice("live captions on, \(locale.identifier, privacy: .public), \(format, privacy: .public)")
        return true
    }

    /// The meeting's first lines, from the pieces: if they're in the other language, listen for that one
    /// instead. The phone's own language is only a guess at what's spoken in the room.
    func check(_ text: String) {
        guard !checked, text.count > 40, let recorder else { return }
        checked = true
        let found: String? = switch NLLanguageRecognizer.dominantLanguage(for: text) {
        case .italian: "it"
        case .english: "en"
        default: nil
        }
        guard let found else { return }
        // Next time, start with the language the room spoke last.
        UserDefaults.standard.set(found, forKey: Self.lastKey)
        guard found != language else { return }
        log.notice("live captions: the room speaks \(found, privacy: .public), switching")
        Task { await start(recorder, language: found) }
    }

    private static let lastKey = "roomLanguage"

    /// What to listen for at first: the language set for meetings, or else what the last room spoke.
    static func guess(_ setting: String) -> String {
        UserDefaults.standard.string(forKey: lastKey) ?? setting
    }

    /// Ready for a new meeting.
    func reset() {
        stop()
        done = []
        checked = false
    }

    func stop() {
        feeder?.finish()
        feeder = nil
        reader?.cancel()
        reader = nil
        recorder?.listen(nil)
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        analyzer = nil
        on = false
        current = ""
    }

    #if DEBUG
    func demo(done: [String], current: String) {
        self.done = done
        self.current = current
        on = true
    }
    #endif

    /// Turns the mic's 16 kHz Float32 into what the speech model wants, on the audio thread.
    private nonisolated final class Feeder: @unchecked Sendable {
        let stream: AsyncStream<AnalyzerInput>
        private let continuation: AsyncStream<AnalyzerInput>.Continuation
        private let converter: AVAudioConverter?
        private let format: AVAudioFormat

        init?(to format: AVAudioFormat) {
            let from = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Clip.sampleRate, channels: 1, interleaved: false)!
            self.format = format
            if format == from {
                converter = nil
            } else {
                guard let c = AVAudioConverter(from: from, to: format) else { return nil }
                converter = c
            }
            (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(64))
        }

        func push(_ buffer: AVAudioPCMBuffer) {
            guard let converter else {
                continuation.yield(AnalyzerInput(buffer: buffer))
                return
            }
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate + 32)
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
            var fed = false
            var error: NSError?
            converter.convert(to: out, error: &error) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true
                status.pointee = .haveData
                return buffer
            }
            if error == nil, out.frameLength > 0 {
                continuation.yield(AnalyzerInput(buffer: out))
            } else {
                Logger(subsystem: "com.fcappa.Verbatim", category: "meetings").error("live captions: convert failed \(error?.localizedDescription ?? "empty", privacy: .public)")
            }
        }

        func finish() { continuation.finish() }
    }
}
