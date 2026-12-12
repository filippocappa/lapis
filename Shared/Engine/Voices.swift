import Accelerate
import AVFoundation
import CoreML
import FluidAudio
import Foundation
import os

/// Tells apart the voices on the other side of a call, once it has ended. Runs on this Mac with
/// FluidAudio's speaker models (downloaded the first time, about 30 MB).
actor Voices {
    static let shared = Voices()

    /// Where the speaker models run. iOS stops an app in the background (the iPhone locked during or after a meeting)
    /// from sending work to the GPU, which FluidAudio's `.all` would use: there they keep to the Neural Engine and the
    /// CPU. A Mac has no such rule.
    #if os(iOS)
    nonisolated static let units: MLComputeUnits? = .cpuAndNeuralEngine
    #else
    nonisolated static let units: MLComputeUnits? = nil
    #endif
    nonisolated static var modelConfiguration: MLModelConfiguration? {
        units.map { MLModelConfigurationUtils.defaultConfiguration(computeUnits: $0) }
    }

    struct Turn: Sendable {
        let start: Double
        let end: Double
        let speaker: String
    }

    private let log = Logger(subsystem: "com.fcappa.Lapis", category: "meetings")

    nonisolated static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Lapis")/Models/speakers", isDirectory: true)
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
        try await manager.prepareModels(directory: Self.folder, configuration: Self.modelConfiguration)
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
        guard prints.count > 1, let found = await self.prints(of: spans, in: file) else { return none }
        let voices = prints.mapValues(Spectral.unit)
        return found.map { e in
            let e = Spectral.unit(e)
            return voices.mapValues { v in zip(e, v).reduce(Float(0)) { $0 + $1.0 * $1.1 } }
        }
    }

    /// A print of each stretch of `file`, in the same space as the meeting's voices (`turns`). Nil when it can't.
    func prints(of spans: [Range<Double>], in file: URL) async -> [[Float]]? {
        guard !spans.isEmpty, let f = try? AVAudioFile(forReading: file) else { return nil }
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
            try await manager.prepareModels(directory: Self.folder, configuration: Self.modelConfiguration)
            let found = try await manager.embedSpans(audioSource: ArrayAudioSampleSource(samples: samples), spans: local)
            return found.count == spans.count ? found : nil
        } catch {
            log.error("couldn't make prints of \(spans.count) stretches: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}

/// Sorts sentences into voices by one print each (spectral clustering), when how many voices is known.
///
/// The diarizer's prints cover 10 s windows, so someone who only answers in 1–3 s bits never gets a print of
/// their own: two Italian men (Marco, Andrea) stayed one voice even when told there were 3 (Dec 2026). A print
/// per sentence does tell them apart. Tests, 4 Dec 2026, share of sentence time given to the right person with
/// the count known: generated meetings 91 → 94%, 88 → 100%, 71 → 100%; six AMI meetings of real people equal or
/// better (47 → 74% on one). Guessing the count from these prints was unreliable (one person split in two), so
/// the count still comes from the diarizer, Calendar, the live voices or Improve.
nonisolated enum Spectral {
    static func unit(_ v: [Float]) -> [Float] {
        let n = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return n > 0 ? v.map { $0 / n } : v
    }

    /// The group (0..<count) of each print. Ng–Jordan–Weiss: likeness (cosine, below 0 counts as 0), normalized
    /// by each print's total, the `count` top eigenvectors, rows to unit length, then k-means.
    static func groups(_ prints: [[Float]], count k: Int) -> [Int]? {
        let n = prints.count
        guard k > 1, n > k else { return nil }
        let x = prints.map(unit)
        var a = [Double](repeating: 0, count: n * n)
        for i in 0..<n {
            for j in (i + 1)..<n {
                let s = max(0, Double(zip(x[i], x[j]).reduce(Float(0)) { $0 + $1.0 * $1.1 }))
                a[i * n + j] = s
                a[j * n + i] = s
            }
        }
        var degree = [Double](repeating: 0, count: n)
        for i in 0..<n { for j in 0..<n { degree[i] += a[i * n + j] } }
        let scale = degree.map { 1 / ($0 + 1e-9).squareRoot() }
        for i in 0..<n { for j in 0..<n { a[i * n + j] *= scale[i] * scale[j] } }
        guard let vectors = topEigenvectors(&a, n: n, count: k) else { return nil }
        // Row i of the n×k vectors, made unit length: where print i sits.
        let points: [[Double]] = (0..<n).map { i in
            let row = (0..<k).map { vectors[$0 * n + i] }
            let len = row.reduce(0) { $0 + $1 * $1 }.squareRoot()
            return len > 0 ? row.map { $0 / len } : row
        }
        return kMeans(points, k: k)
    }

    /// The eigenvectors of the `count` largest eigenvalues of the symmetric n×n `a`, column after column.
    private static func topEigenvectors(_ a: inout [Double], n: Int, count: Int) -> [Double]? {
        var jobz = CChar(UInt8(ascii: "V")), uplo = CChar(UInt8(ascii: "U"))
        var size = __LAPACK_int(n), lda = __LAPACK_int(n), info = __LAPACK_int(0)
        var values = [Double](repeating: 0, count: n)
        var workSize = 0.0, iworkSize = __LAPACK_int(0), lwork = __LAPACK_int(-1), liwork = __LAPACK_int(-1)
        dsyevd_(&jobz, &uplo, &size, &a, &lda, &values, &workSize, &lwork, &iworkSize, &liwork, &info)
        guard info == 0 else { return nil }
        lwork = __LAPACK_int(workSize)
        liwork = iworkSize
        var work = [Double](repeating: 0, count: Int(lwork))
        var iwork = [__LAPACK_int](repeating: 0, count: Int(liwork))
        dsyevd_(&jobz, &uplo, &size, &a, &lda, &values, &work, &lwork, &iwork, &liwork, &info)
        guard info == 0 else { return nil }
        // Ascending: the largest are the last columns.
        return Array(a[(n - count) * n ..< n * n])
    }

    /// Best of 10 k-means++ runs, on a fixed seed so the same meeting always comes out the same.
    private static func kMeans(_ points: [[Double]], k: Int) -> [Int] {
        var rng = SplitMix(seed: 4)
        func distance(_ p: [Double], _ q: [Double]) -> Double { zip(p, q).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) } }
        var best: (cost: Double, labels: [Int])?
        for _ in 0..<10 {
            var centres = [points[Int(rng.next() % UInt64(points.count))]]
            while centres.count < k {
                let d = points.map { p in centres.map { distance(p, $0) }.min()! }
                let total = d.reduce(0, +)
                guard total > 0 else { centres.append(points[centres.count]); continue }
                var r = Double(rng.next() % 1_000_000) / 1_000_000 * total
                var pick = d.count - 1
                for (i, v) in d.enumerated() { r -= v; if r <= 0 { pick = i; break } }
                centres.append(points[pick])
            }
            var labels = [Int](repeating: 0, count: points.count)
            for _ in 0..<50 {
                let next = points.map { p in (0..<k).min { distance(p, centres[$0]) < distance(p, centres[$1]) }! }
                var sums = [[Double]](repeating: [Double](repeating: 0, count: points[0].count), count: k)
                var sizes = [Int](repeating: 0, count: k)
                for (p, l) in zip(points, next) { sizes[l] += 1; for d in p.indices { sums[l][d] += p[d] } }
                for c in 0..<k where sizes[c] > 0 { centres[c] = sums[c].map { $0 / Double(sizes[c]) } }
                if next == labels { break }
                labels = next
            }
            let cost = zip(points, labels).reduce(0) { $0 + distance($1.0, centres[$1.1]) }
            if best == nil || cost < best!.cost { best = (cost, labels) }
        }
        return best!.labels
    }

    private struct SplitMix {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}

/// The other side of a call, written to a temporary file as it's transcribed, so the voices can be told apart
/// at the end. Deleted as soon as the notes are written.
@MainActor
final class CallAudio {
    let url: URL
    private var file: AVAudioFile?

    static let prefix = "lapis-call-"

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
