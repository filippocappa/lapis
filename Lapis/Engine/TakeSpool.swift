import Foundation

/// The dictation being recorded, written to disk once a second while you talk, so a crash or a force quit
/// loses at most the last second: on the next launch it's transcribed and put on the clipboard and in History.
/// Raw 16 kHz mono Float32, deleted once the take is pasted or cancelled.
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

    /// Where a take waits while it's being recovered, so a new dictation can't overwrite it.
    private static let recoveredURL = url.deletingLastPathComponent().appending(path: "Recovering dictation.f32")

    /// What a take that never finished left behind, if anything. It's kept (moved aside) until
    /// `discardRecovered()`, so a crash while recovering doesn't lose it either.
    /// The date is when it was last written to.
    static func leftover() -> (samples: [Float], date: Date)? {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            // A newer unfinished take wins over an older one still waiting.
            try? fm.removeItem(at: recoveredURL)
            try? fm.moveItem(at: url, to: recoveredURL)
        }
        guard let data = try? Data(contentsOf: recoveredURL), data.count >= MemoryLayout<Float>.size else {
            try? fm.removeItem(at: recoveredURL)
            return nil
        }
        let date = (try? fm.attributesOfItem(atPath: recoveredURL.path)[.modificationDate] as? Date) ?? .now
        let samples = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        return (samples, date)
    }

    /// The recovered take is saved in History.
    static func discardRecovered() {
        try? FileManager.default.removeItem(at: recoveredURL)
    }
}
