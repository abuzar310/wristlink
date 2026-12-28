#if DEBUG
import Foundation

/// Made-up readings for screenshots in the simulator: launch with -demo 1, and -screen for another
/// screen than the first. Not in the released app.
enum Demo {
    static var screen: String? { UserDefaults.standard.string(forKey: "screen") }

    static func applyIfAsked() -> Bool {
        if screen == "searching" {
            WatchLink.shared.pretend(.searching)
            return true
        }
        guard UserDefaults.standard.bool(forKey: "demo") else { return false }
        UserDefaults.standard.set(UUID().uuidString, forKey: "watchID")
        let minute: Int64 = 60_000
        let now = Int64(Date.now.timeIntervalSince1970 * 1000)
        let midnight = Int64(Calendar.current.startOfDay(for: .now).timeIntervalSince1970 * 1000)
        var readings: [Reading] = []
        for day in Int64(0)..<30 {
            let start = midnight - day * 24 * 60 * minute
            readings.append(Reading(kind: .sleep, startMs: start - (20 + day * 7 % 45) * minute, endMs: start + (385 + day * 23 % 70) * minute, value: 1))
            for m in stride(from: Int64(0), to: 24 * 60, by: 10) where start + m * minute < now {
                let at = start + m * minute
                let awake = m > 420 && m < 1380
                let busy = awake && [8, 13, 18].contains(m / 60)
                let base: Double = busy ? 98 : awake ? 72 : 54
                let wave = 6 * sin(Double(m) / 47)
                let jitter = Double((m / 10 + day * 3) % 7)
                readings.append(Reading(kind: .heartRate, startMs: at, endMs: at, value: base + wave + jitter))
                if awake {
                    let spread = m + day * 37
                    readings.append(Reading(kind: .steps, startMs: at, endMs: at + 5 * minute, value: Double((busy ? 280 : 18) + spread % 60)))
                    readings.append(Reading(kind: .distance, startMs: at, endMs: at + 5 * minute, value: Double((busy ? 205 : 12) + spread % 42)))
                    if busy && m % 60 == 0 {
                        let floors = 1 + (day + m / 60) % 3
                        readings.append(Reading(kind: .floors, startMs: at, endMs: at + 5 * minute, value: Double(floors)))
                    }
                }
            }
        }
        try? ReadingStore.shared.add(readings)
        WatchLink.shared.pretend(.connected)
        return true
    }
}
#endif
