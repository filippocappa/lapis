import AVFoundation
import Observation
import os

/// The audio of a call, kept next to its notes: both sides mixed into one small file, so any line of the
/// transcript can be heard again. Named by the meeting's start, which stays the same when the note is renamed.
enum MeetingRecording {
    nonisolated private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.fcappa.Lapis", category: "meetings")

    static var folder: URL { MeetingNotes.folder.appendingPathComponent("Recordings", isDirectory: true) }

    static func url(for started: Date) -> URL {
        folder.appendingPathComponent("\(Int(started.timeIntervalSince1970)).m4a")
    }

    /// The recording of a meeting, when there is one.
    static func existing(for started: Date) -> URL? {
        let u = url(for: started)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    /// The recordings of these meetings, each on this device to be read: the ones still in iCloud are downloaded
    /// first. nil when one of them hasn't come down within `wait` seconds. A meeting with no recording gives nil in
    /// the list, not a failure.
    static func downloaded(for meetings: [Date], wait: Double = 120) async -> [URL?]? {
        let fm = FileManager.default
        var out: [URL?] = []
        for started in meetings {
            let u = url(for: started)
            // Not downloaded, a recording is either a file with no data yet or a ".name.icloud" stand-in.
            let standIn = u.deletingLastPathComponent().appendingPathComponent("." + u.lastPathComponent + ".icloud")
            guard fm.fileExists(atPath: u.path) || fm.fileExists(atPath: standIn.path) else { out.append(nil); continue }
            func here() -> Bool {
                var fresh = u
                fresh.removeAllCachedResourceValues()
                guard let v = try? fresh.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
                      v.isUbiquitousItem == true else { return fm.fileExists(atPath: u.path) }
                return v.ubiquitousItemDownloadingStatus == .current
            }
            if !here() {
                try? fm.startDownloadingUbiquitousItem(at: u)
                let until = Date().addingTimeInterval(wait)
                while !here() {
                    guard Date() < until, !Task.isCancelled else {
                        log.error("recording \(u.lastPathComponent, privacy: .public) didn't come down from iCloud")
                        return nil
                    }
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
            out.append(u)
        }
        return out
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

extension MeetingRecording {
    /// How long a recording is, in seconds. nil when it can't be read.
    nonisolated static func seconds(of url: URL) -> Double? {
        guard let f = try? AVAudioFile(forReading: url), f.processingFormat.sampleRate > 0 else { return nil }
        return Double(f.length) / f.processingFormat.sampleRate
    }

    /// Recordings one after the other into one AAC file, for meetings joined into one: each starts `at` seconds
    /// in, with silence before it and for a part that has no recording, so every line still plays from its time.
    /// Written next to `out` first and moved in when done.
    nonisolated static func join(_ parts: [(url: URL?, at: Double)], length: Double, into out: URL) throws {
        let rate = Clip.sampleRate
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false) else { return }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
        ]
        let tmp = out.deletingLastPathComponent().appendingPathComponent("joining-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        // The writer closes when it goes out of scope, before the file is moved in.
        try {
            let writer = try AVAudioFile(forWriting: tmp, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let chunk: AVAudioFrameCount = 160_000
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return }
            var written: Int64 = 0
            func silence(until frame: Int64) throws {
                while written < frame {
                    let n = AVAudioFrameCount(min(Int64(chunk), frame - written))
                    buffer.frameLength = n
                    buffer.floatChannelData![0].update(repeating: 0, count: Int(n))
                    try writer.write(from: buffer)
                    written += Int64(n)
                }
            }
            for part in parts {
                try silence(until: Int64(part.at * rate))
                guard let url = part.url else { continue }
                let file = try AVAudioFile(forReading: url)
                // Every recording Lapis keeps is 16 kHz mono; anything else is left out rather than played at the wrong speed.
                guard file.processingFormat.sampleRate == rate, file.processingFormat.channelCount == 1 else { continue }
                while file.framePosition < file.length {
                    buffer.frameLength = 0
                    try file.read(into: buffer, frameCount: chunk)
                    guard buffer.frameLength > 0 else { break }
                    try writer.write(from: buffer)
                    written += Int64(buffer.frameLength)
                }
            }
            try silence(until: Int64(length * rate))
        }()
        if FileManager.default.fileExists(atPath: out.path) {
            _ = try FileManager.default.replaceItemAt(out, withItemAt: tmp)
        } else {
            try FileManager.default.moveItem(at: tmp, to: out)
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
