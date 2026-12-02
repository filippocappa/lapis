import SwiftData
import SwiftUI
#if os(macOS)
import AppKit
typealias PlatformImage = NSImage
#else
import UIKit
typealias PlatformImage = UIImage
#endif

extension Image {
    init(platform image: PlatformImage) {
        #if os(macOS)
        self.init(nsImage: image)
        #else
        self.init(uiImage: image)
        #endif
    }
}

/// Copy buttons in the app.
enum Clipboard {
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

/// The real icon of the app a dictation went into, or a meeting was in.
struct AppIconView: View {
    let bundleID: String?
    var size: CGFloat = 18

    var body: some View {
        #if os(macOS)
        Image(nsImage: AppIconCache.icon(for: bundleID))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
        #else
        // The Mac's apps aren't on the iPhone: their icons come from the Mac, through iCloud.
        if let image = AppIconCache.shared.icon(for: bundleID) {
            Image(uiImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        } else {
            Image(systemName: "app.fill")
                .resizable()
                .foregroundStyle(.quaternary)
                .padding(size * 0.08)
                .frame(width: size, height: size)
        }
        #endif
    }
}

/// App icons kept in iCloud (Verbatim's container, outside the Documents folder people see), by bundle ID,
/// so the iPhone can show the Mac's apps.
enum SyncedIcons {
    static func folder() -> URL? {
        MeetingNotes.cloudFolder?.deletingLastPathComponent().appending(path: "Icons", directoryHint: .isDirectory)
    }

    static func file(_ bundleID: String) -> URL? {
        folder()?.appending(path: bundleID.replacingOccurrences(of: "/", with: "_") + ".png")
    }
}

#if os(macOS)
enum AppIconCache {
    private static var cache: [String: NSImage] = [:]

    static func icon(for bundleID: String?) -> NSImage {
        let key = bundleID ?? ""
        if let hit = cache[key] { return hit }
        let image: NSImage
        if let bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            image = NSWorkspace.shared.icon(forFile: url.path)
            share(image, as: bundleID)
        } else {
            image = NSWorkspace.shared.icon(for: .application)
        }
        cache[key] = image
        return image
    }

    /// Every app a dictation went into or a meeting was in, and the call apps' icons.
    static func shareKnownApps() {
        guard MeetingNotes.inCloud else { return }
        var ids = Set(MeetingIcon.apps.values)
        let rows = (try? Store.context.fetch(FetchDescriptor<Dictation>())) ?? []
        ids.formUnion(rows.compactMap(\.appBundleID))
        ids.formUnion(MeetingFile.all().compactMap(\.bundleID))
        share(ids)
    }

    /// Puts the icons of these apps in iCloud for the iPhone, the ones not there yet.
    static func share(_ bundleIDs: some Sequence<String>) {
        for id in Set(bundleIDs) where !id.isEmpty {
            guard let file = SyncedIcons.file(id), !FileManager.default.fileExists(atPath: file.path),
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { continue }
            share(NSWorkspace.shared.icon(forFile: url.path), as: id)
        }
    }

    private static func share(_ image: NSImage, as bundleID: String) {
        guard let file = SyncedIcons.file(bundleID), !FileManager.default.fileExists(atPath: file.path) else { return }
        let side = 128
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? png.write(to: file)
    }
}
#else
/// The icons the Mac put in iCloud. A miss is asked for, and shows once it's downloaded.
@MainActor @Observable
final class AppIconCache {
    static let shared = AppIconCache()
    @ObservationIgnored private var cache: [String: UIImage] = [:]
    /// Goes up when CloudFiles sees new icons, to try the misses again.
    var version = 0
    @ObservationIgnored private var missed: [String: Int] = [:]

    func icon(for bundleID: String?) -> UIImage? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        if let hit = cache[bundleID] { return hit }
        guard missed[bundleID] != version, let file = SyncedIcons.file(bundleID) else { return nil }
        if let image = UIImage(contentsOfFile: file.path) {
            cache[bundleID] = image
            return image
        }
        missed[bundleID] = version
        try? FileManager.default.startDownloadingUbiquitousItem(at: file)
        return nil
    }
}
#endif

/// Logos of web call services, fetched once (as the site's icon) and kept in Application Support.
@MainActor
@Observable
final class ServiceLogos {
    static let shared = ServiceLogos()
    private(set) var images: [String: PlatformImage] = [:]
    @ObservationIgnored private var loading: Set<String> = []

    private static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("\(AppInfo.name)/Logos", isDirectory: true)
    }

    func image(_ domain: String) -> PlatformImage? {
        if let image = images[domain] { return image }
        load(domain)
        return nil
    }

    func load(_ domain: String) {
        guard images[domain] == nil, !loading.contains(domain) else { return }
        loading.insert(domain)
        let file = Self.folder.appendingPathComponent("\(domain).png")
        Task {
            if let data = try? Data(contentsOf: file), let image = PlatformImage(data: data) { images[domain] = image; return }
            // Only the service's domain is sent, nothing about the call.
            guard let url = URL(string: "https://www.google.com/s2/favicons?domain=\(domain)&sz=64"),
                  let (data, resp) = try? await URLSession.shared.data(from: url),
                  (resp as? HTTPURLResponse)?.statusCode == 200, let image = PlatformImage(data: data) else {
                loading.remove(domain)
                return
            }
            try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try? data.write(to: file)
            images[domain] = image
        }
    }
}
