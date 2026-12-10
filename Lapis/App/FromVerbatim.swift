import Foundation
import os

/// The app was called Verbatim until Dec 2026, with the bundle ID com.fcappa.Verbatim. A new ID is a new app to
/// macOS, so the first launch of Lapis brings over what Verbatim kept on this Mac: the settings, the library
/// (History, Dictionary, snippets, unsent takes), the speech models, voice prints, logos and the bot's Chrome, and
/// the notes kept off iCloud. Meetings in iCloud Drive and keys in the Keychain stay where they are (see
/// Store.iCloudID and Keychain). Permissions can't be carried over: the setup window shows again to ask for them.
enum FromVerbatim {
    static let bundleID = "com.fcappa.Verbatim"
    static let name = "Verbatim"
    private static let doneKey = "movedFromVerbatim"
    private static let log = Logger(subsystem: AppInfo.bundleID, category: "rename")

    /// Before anything reads the settings or opens the library.
    static func move() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: doneKey) else { return }

        if let old = defaults.persistentDomain(forName: bundleID), !old.isEmpty,
           defaults.persistentDomain(forName: AppInfo.bundleID)?.isEmpty ?? true {
            defaults.setPersistentDomain(old, forName: AppInfo.bundleID)
            defaults.set(false, forKey: Prefs.Key.didOnboard)
            log.notice("settings brought over from Verbatim")
        }

        let fm = FileManager.default
        let support = URL.applicationSupportDirectory
        let documents = fm.homeDirectoryForCurrentUser.appending(path: "Documents", directoryHint: .isDirectory)
        let folders = [
            (support.appending(path: bundleID), support.appending(path: AppInfo.bundleID)),
            (support.appending(path: name), support.appending(path: AppInfo.name)),
            (documents.appending(path: "\(name) Meetings"), documents.appending(path: "\(AppInfo.name) Meetings")),
        ]
        for (old, new) in folders where fm.fileExists(atPath: old.path) && !fm.fileExists(atPath: new.path) {
            do {
                try fm.moveItem(at: old, to: new)
                log.notice("moved \(old.path, privacy: .public) to \(new.path, privacy: .public)")
            } catch {
                log.error("couldn't move \(old.path, privacy: .public): \(error, privacy: .public)")
            }
        }

        // The notes folder picked in Settings, if it was the old default one.
        if let path = defaults.string(forKey: Prefs.Key.meetingsFolder), path.hasSuffix("/\(name) Meetings") {
            defaults.set(documents.appending(path: "\(AppInfo.name) Meetings").path, forKey: Prefs.Key.meetingsFolder)
        }
        defaults.set(true, forKey: doneKey)
    }
}
