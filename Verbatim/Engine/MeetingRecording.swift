import AVFoundation
import Observation
import os

/// The audio of a call, kept next to its notes: both sides mixed into one small file, so any line of the
/// transcript can be heard again. Named by the meeting's start, which stays the same when the note is renamed.
enum MeetingRecording {
    nonisolated private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.fcappa.Verbatim", category: "meetings")

    static var folder: URL { MeetingNotes.folder.appendingPathComponent("Recordings", isDirectory: true) }

    static func url(for started: Date) -> URL {
        folder.appendingPathComponent("\(Int(started.timeIntervalSince1970)).m4a")
    }

    /// The recording of a meeting, when there is one.
    static func existing(for started: Date) -> URL? {
        let u = url(for: started)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    /// Mixes the two sides (16 kHz mono files that start together) into AAC. A side can be missing.
    static func save(_ sides: [URL], started: Date) async {
        let out = url(for: started)
        let dir = folder
        let ok = await Task.detached(priority: .utility) { () -> Bool in
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try mix(sides, into: out)
                return true
            } catch {
                try? FileManager.default.removeItem(at: out)
                log.error("couldn't keep the call audio: \(error.localizedDescription, privacy: .public)")
                return false
            }
        }.value
        if ok { log.notice("call audio kept") }
    }

    nonisolated private static func mix(_ sides: [URL], into out: URL) throws {
        let files = try sides.map { try AVAudioFile(forReading: $0) }
        guard let first = files.first else { return }
        let format = first.processingFormat
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
        ]
        let writer = try AVAudioFile(forWriting: out, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let chunk: AVAudioFrameCount = 160_000
        let total = files.map(\.length).max() ?? 0
        guard let sum = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk),
              let part = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return }
        var done: AVAudioFramePosition = 0
        while done < total {
            let n = AVAudioFrameCount(min(Int64(chunk), total - done))
            sum.frameLength = n
            let s = sum.floatChannelData![0]
            s.update(repeating: 0, count: Int(n))
            for f in files where f.framePosition < f.length {
                part.frameLength = 0
                try f.read(into: part, frameCount: n)
                let p = part.floatChannelData![0]
                for i in 0..<Int(part.frameLength) { s[i] += p[i] }
            }
            for i in 0..<Int(n) { s[i] = max(-1, min(1, s[i])) }
            try writer.write(from: sum)
            done += Int64(n)
        }
    }
}

/// Plays a meeting's recording from a line of its transcript.
@MainActor @Observable
final class NotePlayer {
    static let shared = NotePlayer()

    private(set) var url: URL?
    private(set) var playing = false
    private(set) var time: Double = 0
    private(set) var length: Double = 0
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var ticker: Task<Void, Never>?

    private init() {}

    func play(_ url: URL, at seconds: Double) {
        if self.url != url || player == nil {
            stop()
            guard let p = try? AVAudioPlayer(contentsOf: url) else { return }
            player = p
            self.url = url
            length = p.duration
        }
        // A second early, so the start of the sentence isn't cut.
        player?.currentTime = max(0, min(seconds - 1, length))
        player?.play()
        playing = true
        follow()
    }

    func toggle() {
        guard let player else { return }
        if player.isPlaying { player.pause(); playing = false } else { player.play(); playing = true; follow() }
    }

    func seek(to seconds: Double) {
        player?.currentTime = max(0, min(seconds, length))
        time = player?.currentTime ?? 0
    }

    func skip(_ seconds: Double) { seek(to: (player?.currentTime ?? 0) + seconds) }

    func stop() {
        ticker?.cancel()
        player?.stop()
        player = nil
        url = nil
        playing = false
        time = 0
    }

    private func follow() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let p = self.player else { return }
                self.time = p.currentTime
                if !p.isPlaying { self.playing = false; return }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }
}
