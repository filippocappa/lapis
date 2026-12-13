import Foundation

/// Files in Lapis's iCloud container, which may be only in iCloud on this device: a file with no data yet, or a
/// ".name.icloud" stand-in next to where it will be.
enum CloudFile {
    /// Where iCloud keeps `url` until it's downloaded, on devices that use stand-ins.
    static func standIn(for url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".icloud")
    }

    /// Whether there's such a file, here or only in iCloud.
    static func exists(_ url: URL) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: url.path) || fm.fileExists(atPath: standIn(for: url).path)
    }

    /// Whether `url` can be read now. A file outside iCloud is, when it's there.
    static func isHere(_ url: URL) -> Bool {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        guard let v = try? fresh.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
              v.isUbiquitousItem == true else { return FileManager.default.fileExists(atPath: url.path) }
        return v.ubiquitousItemDownloadingStatus == .current
    }

    /// `url` brought down from iCloud, waiting up to `wait` seconds. nil when there's no such file, false when it
    /// didn't come in time.
    static func download(_ url: URL, wait: Double) async -> Bool? {
        guard exists(url) else { return nil }
        if isHere(url) { return true }
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        let until = Date().addingTimeInterval(wait)
        while !isHere(url) {
            guard Date() < until, !Task.isCancelled else { return false }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return true
    }

    /// Asks iCloud for every file in `folder` not on this device yet, without waiting.
    static func fetchAll(in folder: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix(".") && name.hasSuffix(".icloud") {
            try? FileManager.default.startDownloadingUbiquitousItem(at: folder.appending(path: name))
        }
    }
}
