import AVFoundation
import FluidAudio
import Foundation
import os

/// Tells apart the voices on the other side of a call, once it has ended. Runs on this Mac with
/// FluidAudio's speaker models (downloaded the first time, about 30 MB).
actor Voices {
    static let shared = Voices()

    struct Turn: Sendable {
        let start: Double
        let end: Double
        let speaker: String
    }

    private let log = Logger(subsystem: "com.fcappa.Verbatim", category: "meetings")

    nonisolated static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Verbatim")/Models/speakers", isDirectory: true)
    }

    /// Who spoke when, in the recording of the other side, and a print of each voice (see VoiceBook).
    /// The models are loaded for this and dropped after.
    /// `atLeast`: how many voices there were at least, when that's known some other way (the live voices).
    /// `exactly`: how many there were, when you said so.
    func turns(in file: URL, atLeast: Int? = nil, exactly: Int? = nil) async throws -> (turns: [Turn], prints: [String: [Float]]) {
        let started = Date()
        var config = OfflineDiarizerConfig.default
        if let atLeast, atLeast > 1 { config.clustering.minSpeakers = atLeast }
        if let exactly, exactly > 0 { config.clustering.numSpeakers = exactly }
        #if DEBUG
        let d = UserDefaults.standard
        // Arguments come in as text: double(forKey:) reads them.
        func number(_ k: String) -> Double? { d.object(forKey: k) == nil ? nil : d.double(forKey: k) }
        if d.bool(forKey: "reembed") { config.zeroVoteReembed = .init(enabled: true, minDurationSeconds: number("reembedMin") ?? 0.4) }
        if let v = number("minEmbed") { config.embedding.minSegmentDurationSeconds = v }
        if let v = number("threshold") { config.clustering.threshold = v }
        #endif
        let manager = OfflineDiarizerManager(config: config)
        try await manager.prepareModels(directory: Self.folder)
        let result = try await manager.process(file)
        let turns = result.segments.map { Turn(start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds), speaker: $0.speakerId) }
        log.notice("voices: \(Set(turns.map(\.speaker)).count) (at least \(atLeast ?? 0), exactly \(exactly ?? 0)) in \(Date().timeIntervalSince(started), format: .fixed(precision: 1)) s")
        return (turns, result.speakerDatabase ?? [:])
    }

    /// How much each stretch of `file` sounds like each of the meeting's voices (`prints`, from `turns`): cosine,
    /// 1 for the same voice. Empty when it can't tell. For sentences the turns got wrong: they miss a quick reply
    /// between two sentences of someone else ("Quanto chiede?", "Legend. Thanks, Sara!", Dec 2026), and give a short
    /// answer to whoever asked ("About 60% organic.").
    func likeness(_ spans: [Range<Double>], in file: URL, among prints: [String: [Float]]) async -> [[String: Float]] {
        let none = spans.map { _ in [String: Float]() }
        guard !spans.isEmpty, prints.count > 1, let f = try? AVAudioFile(forReading: file) else { return none }
        let rate = f.processingFormat.sampleRate
        // Only the stretches, one after another.
        var samples: [Float] = []
        var local: [Range<Double>] = []
        for span in spans {
            let from = AVAudioFramePosition(max(0, span.lowerBound) * rate)
            let count = AVAudioFrameCount(max(0, span.upperBound - span.lowerBound) * rate)
            let start = Double(samples.count) / rate
            if count > 0, from < f.length, let buffer = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: count) {
                f.framePosition = from
                try? f.read(into: buffer, frameCount: count)
                if let channel = buffer.floatChannelData?[0] {
                    samples += UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
                }
            }
            // An empty stretch still needs a place: a sliver that embeds to nothing useful.
            if Double(samples.count) / rate <= start { samples += [Float](repeating: 0, count: Int(rate * 0.1)) }
            local.append(start..<(Double(samples.count) / rate))
        }
        do {
            let manager = OfflineDiarizerManager(config: .default)
            try await manager.prepareModels(directory: Self.folder)
            let found = try await manager.embedSpans(audioSource: ArrayAudioSampleSource(samples: samples), spans: local)
            func unit(_ v: [Float]) -> [Float] {
                let n = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
                return n > 0 ? v.map { $0 / n } : v
            }
            let voices = prints.mapValues(unit)
            return found.map { e in
                let e = unit(e)
                return voices.mapValues { v in zip(e, v).reduce(Float(0)) { $0 + $1.0 * $1.1 } }
            }
        } catch {
            log.error("couldn't match the missed sentences to voices: \(error.localizedDescription, privacy: .public)")
            return none
        }
    }
}

/// The other side of a call, written to a temporary file as it's transcribed, so the voices can be told apart
/// at the end. Deleted as soon as the notes are written.
@MainActor
final class CallAudio {
    let url: URL
    private var file: AVAudioFile?

    static let prefix = "verbatim-call-"

    init() {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("\(Self.prefix)\(UUID().uuidString).caf")
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Clip.sampleRate, channels: 1, interleaved: false)!
        file = try? AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    func append(_ samples: [Float]) {
        guard let file, !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        try? file.write(from: buffer)
    }

    /// Finishes the file. Returns it if there's anything in it.
    func close() -> URL? {
        let frames = file?.length ?? 0
        file?.close()
        file = nil
        return frames > Int64(Clip.sampleRate) ? url : nil
    }

    func delete() {
        file = nil
        try? FileManager.default.removeItem(at: url)
    }

    /// Leftovers from a call the app didn't finish (it quit or crashed).
    static func deleteLeftovers() {
        let tmp = FileManager.default.temporaryDirectory
        for f in (try? FileManager.default.contentsOfDirectory(atPath: tmp.path)) ?? [] where f.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: tmp.appendingPathComponent(f))
        }
    }
}
