import CoreLocation
import os

/// Where this Mac or iPhone is, for a meeting whose Calendar event doesn't say: "Via Roma 1, Torino".
/// Only read when "Where you are" is on in Settings → Meetings. The Mac finds itself by Wi-Fi, to about the street.
@MainActor
final class MeetingPlace: NSObject, CLLocationManagerDelegate {
    static let shared = MeetingPlace()
    private let manager = CLLocationManager()
    private var asking: CheckedContinuation<Bool, Never>?
    private var finding: CheckedContinuation<CLLocation?, Never>?
    private let log = Logger(subsystem: AppInfo.bundleID, category: "meetings")

    override private init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    var allowed: Bool {
        #if os(macOS)
        manager.authorizationStatus == .authorizedAlways
        #else
        [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus)
        #endif
    }

    /// Asks for Location access. Returns whether it was given.
    func requestAccess() async -> Bool {
        if allowed { return true }
        guard manager.authorizationStatus == .notDetermined else { return false }
        return await withCheckedContinuation { c in
            asking = c
            manager.requestWhenInUseAuthorization()
        }
    }

    /// Where this device is now, as a street and town. nil when it's off, not allowed, or not found within 15 s.
    func current() async -> String? {
        guard Prefs.meetingLocation, allowed, finding == nil else { return nil }
        let location: CLLocation? = await withCheckedContinuation { c in
            finding = c
            manager.requestLocation()
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(15))
                self?.found(nil)
            }
        }
        guard let location else { return nil }
        do {
            guard let p = try await CLGeocoder().reverseGeocodeLocation(location).first else { return nil }
            var parts: [String] = []
            for s in [p.name, p.locality].compactMap({ $0 }) where !s.isEmpty && !parts.contains(s) { parts.append(s) }
            return parts.isEmpty ? nil : parts.joined(separator: ", ")
        } catch {
            log.error("couldn't name the place: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func found(_ location: CLLocation?) {
        finding?.resume(returning: location)
        finding = nil
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let last = locations.last
        MainActor.assumeIsolated { found(last) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let why = error.localizedDescription
        MainActor.assumeIsolated {
            log.error("couldn't find where this device is: \(why, privacy: .public)")
            found(nil)
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        MainActor.assumeIsolated {
            guard status != .notDetermined else { return }
            asking?.resume(returning: allowed)
            asking = nil
        }
    }
}
