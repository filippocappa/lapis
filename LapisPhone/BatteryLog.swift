import os
import SwiftUI
import UIKit

/// What taking notes costs the iPhone's battery: the level at the start and the end of each recording, how long it
/// ran in the background (locked or in another app), and how warm the phone got. Kept for the last recordings, to
/// tell whether hours of notes are sustainable, and written to the "meetings" log every few minutes on the way.
@MainActor
final class BatteryLog {
    static let shared = BatteryLog()

    struct Run: Codable, Identifiable {
        var started: Date
        var minutes: Double
        /// Battery level, 0…1.
        var from: Float
        var to: Float
        /// On the charger at some point: its numbers say nothing about the drain.
        var charged: Bool
        var backgroundMinutes: Double
        /// `ProcessInfo.ThermalState` raw value: 0 nominal, 1 fair, 2 serious, 3 critical.
        var hottest: Int
        var lowPower: Bool

        var id: Date { started }
        /// Battery points an hour, when there's enough to tell (ten minutes, off the charger, a level both times).
        var perHour: Double? {
            guard !charged, minutes >= 10, from >= 0, to >= 0 else { return nil }
            return Double(from - to) * 100 / (minutes / 60)
        }
    }

    private static let key = "batteryRuns"
    private static let kept = 12
    /// How often the log gets a line while recording.
    private static let every: TimeInterval = 300

    private var started: Date?
    private var from: Float = -1
    private var charged = false
    private var hottest = 0
    private var lowPower = false
    private var background: TimeInterval = 0
    private var lastTick = Date()
    private var lastLine = Date()
    private let log = Logger(subsystem: AppInfo.bundleID, category: "meetings")

    private init() {}

    private var device: UIDevice { UIDevice.current }
    private var onCharger: Bool { device.batteryState == .charging || device.batteryState == .full }

    func begin() {
        device.isBatteryMonitoringEnabled = true
        let now = Date()
        started = now
        from = device.batteryLevel
        charged = onCharger
        hottest = ProcessInfo.processInfo.thermalState.rawValue
        lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        background = 0
        lastTick = now
        lastLine = now
        log.notice("battery at the start: \(self.describe(self.from), privacy: .public)\(self.charged ? " (charging)" : "", privacy: .public), thermal \(self.hottest, privacy: .public), low power \(self.lowPower, privacy: .public)")
    }

    /// From the recording's meter loop, a few times a second.
    func tick() {
        guard let started else { return }
        let now = Date()
        // A long gap is the app asleep, not time in the background: count up to a few seconds of it.
        if UIApplication.shared.applicationState == .background { background += min(now.timeIntervalSince(lastTick), 5) }
        lastTick = now
        charged = charged || onCharger
        lowPower = lowPower || ProcessInfo.processInfo.isLowPowerModeEnabled
        let thermal = ProcessInfo.processInfo.thermalState.rawValue
        if thermal > hottest {
            hottest = thermal
            if thermal >= ProcessInfo.ThermalState.serious.rawValue {
                log.error("the iPhone is getting hot while recording (thermal \(thermal, privacy: .public))")
            }
        }
        guard now.timeIntervalSince(lastLine) >= Self.every else { return }
        lastLine = now
        log.notice("battery after \(Int(now.timeIntervalSince(started) / 60), privacy: .public) min: \(self.describe(self.device.batteryLevel), privacy: .public) (from \(self.describe(self.from), privacy: .public)), \(Int(self.background / 60), privacy: .public) min in the background, thermal \(thermal, privacy: .public)")
    }

    func end() {
        guard let started else { return }
        self.started = nil
        let run = Run(started: started, minutes: Date().timeIntervalSince(started) / 60, from: from,
                      to: device.batteryLevel, charged: charged || onCharger, backgroundMinutes: background / 60,
                      hottest: hottest, lowPower: lowPower)
        device.isBatteryMonitoringEnabled = false
        let rate = run.perHour.map { String(format: "%.1f%%/h", $0) } ?? "no rate"
        log.notice("battery at the end: \(self.describe(run.from), privacy: .public) → \(self.describe(run.to), privacy: .public) in \(Int(run.minutes), privacy: .public) min, \(rate, privacy: .public), \(Int(run.backgroundMinutes), privacy: .public) min in the background, hottest \(run.hottest, privacy: .public)")
        guard run.minutes >= 1 else { return }
        var runs = Self.runs
        runs.insert(run, at: 0)
        if let data = try? JSONEncoder().encode(Array(runs.prefix(Self.kept))) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    static var runs: [Run] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Run].self, from: data)) ?? []
    }

    /// Points an hour over the recordings that tell: their whole drop over their whole time.
    static var perHour: Double? {
        let telling = runs.filter { $0.perHour != nil }
        let hours = telling.reduce(0) { $0 + $1.minutes / 60 }
        guard hours > 0 else { return nil }
        return Double(telling.reduce(Float(0)) { $0 + $1.from - $1.to }) * 100 / hours
    }

    private func describe(_ level: Float) -> String { level < 0 ? "unknown" : "\(Int((level * 100).rounded()))%" }
}

/// Settings → Battery: what the recent recordings cost.
struct BatteryPage: View {
    private let runs = BatteryLog.runs

    var body: some View {
        Form {
            Section {
                if let rate = BatteryLog.perHour {
                    LabeledContent("Per hour", value: String(format: "about %.0f%%", rate))
                    if rate > 0 {
                        LabeledContent("From full", value: String(format: "about %.0f hours", 100 / rate))
                    }
                } else {
                    Text("Record ten minutes or more off the charger to see what an hour of notes costs.")
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text("Measured while Lapis listens, live captions and voices included; writing the recap after comes on top.")
            }
            if !runs.isEmpty {
                Section("Recent recordings") {
                    ForEach(runs) { run in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(run.started, format: .dateTime.day().month().hour().minute())
                                Spacer()
                                Text(run.perHour.map { String(format: "%.0f%%/h", $0) } ?? (run.charged ? "charging" : "—"))
                                    .foregroundStyle(.secondary)
                            }
                            Text(detail(run)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Battery")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func detail(_ run: BatteryLog.Run) -> String {
        var parts = ["\(Int(run.minutes.rounded())) min"]
        if run.from >= 0, run.to >= 0 { parts.append("\(Int((run.from * 100).rounded()))% → \(Int((run.to * 100).rounded()))%") }
        if run.backgroundMinutes >= 1 { parts.append("\(Int(run.backgroundMinutes.rounded())) min locked or away") }
        if run.hottest >= 2 { parts.append(run.hottest == 3 ? "very hot" : "hot") }
        if run.lowPower { parts.append("Low Power Mode") }
        return parts.joined(separator: " · ")
    }
}
