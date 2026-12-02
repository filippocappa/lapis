import Foundation
import Observation

/// Watches the Verbatim folder in iCloud Drive. The iPhone only knows a file's name until it's asked for,
/// so every note is downloaded as soon as it appears; recordings are downloaded when a meeting is opened.
/// `version` goes up whenever something arrived or changed, for the lists to reload.
@MainActor @Observable
final class CloudFiles {
    static let shared = CloudFiles()

    private(set) var version = 0
    /// Recordings that are in iCloud, by file name, and whether they're on this iPhone yet.
    private(set) var recordings: [String: Bool] = [:]

    @ObservationIgnored private let query = NSMetadataQuery()
    @ObservationIgnored private var iconCount = 0
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private init() {}

    func start() {
        guard observers.isEmpty else { return }
        // Documents: the notes and recordings. Data: the Mac's app icons, in Icons/ outside Documents.
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope, NSMetadataQueryUbiquitousDataScope]
        query.predicate = NSPredicate(format: "%K LIKE '*'", NSMetadataItemFSNameKey)
        for name in [Notification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: query, queue: .main) { _ in
                MainActor.assumeIsolated { CloudFiles.shared.update() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: MeetingNotes.folderChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { CloudFiles.shared.version += 1 }
        })
        query.start()
    }

    /// A note was written on this iPhone: the lists read the folder again.
    func refresh() { version += 1 }

    /// Asks iCloud for a file this iPhone doesn't have yet.
    func download(_ url: URL) {
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
    }

    /// The meeting's recording, downloaded first if it's only in iCloud. Nil when there's none.
    func recording(for started: Date) async -> URL? {
        let url = MeetingRecording.url(for: started)
        for _ in 0..<600 {
            if let here = MeetingRecording.existing(for: started) { return here }
            guard recordings[url.lastPathComponent] != nil else {
                // The query may not have looked yet.
                if version == 0 { try? await Task.sleep(for: .milliseconds(300)); continue }
                return nil
            }
            download(url)
            try? await Task.sleep(for: .milliseconds(500))
            if Task.isCancelled { return nil }
        }
        return nil
    }

    private func update() {
        query.disableUpdates()
        defer { query.enableUpdates() }
        var recs: [String: Bool] = [:]
        var icons = 0
        for case let item as NSMetadataItem in query.results {
            guard let url = item.value(forAttribute: NSMetadataItemURLKey) as? URL else { continue }
            let status = item.value(forAttribute: NSMetadataUbiquitousItemDownloadingStatusKey) as? String
            let here = status == NSMetadataUbiquitousItemDownloadingStatusCurrent
            if url.pathExtension == "md", !here { download(url) }
            if url.pathExtension == "m4a" { recs[url.lastPathComponent] = here }
            if url.pathExtension == "png", url.deletingLastPathComponent().lastPathComponent == "Icons" {
                if here { icons += 1 } else { download(url) }
            }
        }
        recordings = recs
        // New icons from the Mac: try the ones that were missing.
        if icons != iconCount { iconCount = icons; AppIconCache.shared.version += 1 }
        version += 1
    }
}
