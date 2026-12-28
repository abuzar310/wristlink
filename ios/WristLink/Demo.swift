#if DEBUG
import Foundation

/// Made-up readings for screenshots in the simulator: launch with -demo. Not in the released app.
enum Demo {
    static func applyIfAsked() {
        guard ProcessInfo.processInfo.arguments.contains("-demo") else { return }
        UserDefaults.standard.set(UUID().uuidString, forKey: "watchID")
        let midnight = Int64(Calendar.current.startOfDay(for: .now).timeIntervalSince1970 * 1000)
        let minutes = max(30, Int64(Date.now.timeIntervalSince1970 * 1000) - midnight) / 60_000
        var readings = [Reading(kind: .sleep, startMs: midnight - 40 * 60_000, endMs: midnight + 380 * 60_000, value: 1)]
        for m in stride(from: Int64(0), to: minutes, by: 10) {
            let at = midnight + m * 60_000
            readings.append(Reading(kind: .heartRate, startMs: at, endMs: at, value: 62 + 14 * sin(Double(m) / 70) + Double(m % 7)))
            if m > 400 {
                readings.append(Reading(kind: .steps, startMs: at, endMs: at + 300_000, value: Double(20 + m % 130)))
                readings.append(Reading(kind: .distance, startMs: at, endMs: at + 300_000, value: Double(15 + m % 95)))
            }
        }
        try? ReadingStore.shared.add(readings)
        WatchLink.shared.pretend(.connected)
    }
}
#endif
