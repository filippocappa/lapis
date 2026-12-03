import Foundation

/// The dictation being recorded, written to disk once a second while you talk, so a crash or a force quit
/// loses at most the last second: on the next launch it's transcribed and put on the clipboard and in History.
/// Raw 16 kHz mono Float32, deleted as soon as the take is pasted or cancelled.
enum TakeSpool {
    static let url = URL.applicationSupportDirectory
        .appending(path: AppInfo.bundleID, directoryHint: .isDirectory)
        .appending(path: "Unfinished dictation.f32")

    private static var handle: FileHandle?
    /// Samples already on disk, counted from the start of the take.
    private(set) static var written = 0

    /// A new take: empty file.
    static func open() {
        close()
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard fm.createFile(atPath: url.path, contents: nil) else { return }
        handle = try? FileHandle(forWritingTo: url)
    }

    /// Appends what was recorded since the last call.
    static func append(_ samples: [Float]) {
        guard let handle, !samples.isEmpty else { return }
        let data = samples.withUnsafeBufferPointer { Data(buffer: $0) }
        do { try handle.write(contentsOf: data); written += samples.count } catch { close() }
    }

    private static func close() {
        try? handle?.close()
        handle = nil
        written = 0
    }

    /// The take is done with (pasted, cancelled, or nothing heard).
    static func discard() {
        close()
        try? FileManager.default.removeItem(at: url)
    }

    /// What a take that never finished left behind, if anything; the file is removed either way.
    /// The date is when it was last written to.
    static func leftover() -> (samples: [Float], date: Date)? {
        defer { try? FileManager.default.removeItem(at: url) }
        guard let data = try? Data(contentsOf: url), data.count >= MemoryLayout<Float>.size else { return nil }
        let date = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? .now
        let samples = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        return (samples, date)
    }
}
