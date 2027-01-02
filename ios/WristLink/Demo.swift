#if DEBUG
import Foundation

/// Made-up readings for screenshots in the simulator: launch with -demo 1, and -screen for another
/// screen than the first, and -days for fewer than thirty. Not in the released app.
enum Demo {
    static var isOn: Bool { UserDefaults.standard.bool(forKey: "demo") }
    static var screen: String? { UserDefaults.standard.string(forKey: "screen") }

    static func applyIfAsked() -> Bool {
        if screen == "searching" {
            WatchLink.shared.pretend(.searching)
            return true
        }
        guard isOn else { return false }
        UserDefaults.standard.set(UUID().uuidString, forKey: "watchID")
        let minute: Int64 = 60_000
        let now = Int64(Date.now.timeIntervalSince1970 * 1000)
        let midnight = Int64(Calendar.current.startOfDay(for: .now).timeIntervalSince1970 * 1000)
        var readings: [Reading] = []
        let days = UserDefaults.standard.integer(forKey: "days")
        for day in Int64(0)..<Int64(days > 0 ? days : 30) {
            let start = midnight - day * 24 * 60 * minute
            readings.append(Reading(kind: .sleep, startMs: start - (20 + day * 7 % 45) * minute, endMs: start + (385 + day * 23 % 70) * minute, value: 1))
            for m in stride(from: Int64(0), to: 24 * 60, by: 10) where start + m * minute < now {
                let at = start + m * minute
                let awake = m > 420 && m < 1380
                let busy = awake && [8, 13, 18].contains(m / 60)
                let base: Double = busy ? 98 : awake ? 72 : 51 + Double(day * 3 % 8)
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
        var totals: [DayTotal] = []
        for day in Int64(0)..<Int64(days > 0 ? days : 30) {
            let start = midnight - day * 24 * 60 * minute
            let whole = Double(2050 + day * 137 % 420)
            // Today's is still growing
            let sofar = max(250, whole * Double(now - midnight) / Double(24 * 60 * minute))
            totals.append(DayTotal(kind: .calories, dayMs: start, atMs: day == 0 ? now : start + 24 * 60 * minute, value: day == 0 ? sofar : whole))
            // What the heart did outside workouts: more on some days than on others
            let moved = Double(38 + day * 29 % 64)
            totals.append(DayTotal(kind: .load, dayMs: start, atMs: day == 0 ? now : start + 24 * 60 * minute,
                                   value: day == 0 ? max(12, moved * Double(now - midnight) / Double(24 * 60 * minute)) : moved))
        }
        let parts = days > 0 ? [] : workouts(midnight: midnight).filter { $0.endMs < now }
        // During a workout the heart rate goes with what the workout says
        for part in parts where part.field == .averageHeartRate {
            readings.removeAll { $0.kind == .heartRate && $0.startMs >= part.startMs && $0.startMs < part.endMs }
            for (i, at) in stride(from: part.startMs, to: part.endMs, by: Int64.Stride(minute)).enumerated() {
                readings.append(Reading(kind: .heartRate, startMs: at, endMs: at, value: part.value + 22 * sin(Double(i) / 4) - Double(max(0, 6 - i)) * 6))
            }
        }
        try? ReadingStore.shared.add(readings, parts: parts, totals: totals)
        PlanStore.shared.pretend(plans)
        WatchLink.shared.pretend(.connected)
        if screen == "health" || screen == "workouts-offer" { AppleHealth.shared.pretendOn() }
        return true
    }

    private static var plans: [Plan] {
        func line(_ exercise: Exercise, _ sets: Int, _ reps: Int, _ kg: Double? = nil) -> Plan.Item {
            Plan.Item(exercise: exercise.rawValue, sets: sets, reps: reps, kg: kg)
        }
        return [
            Plan(name: "Push day", items: [line(.benchPress, 4, 10, 62.5), line(.inclinePress, 3, 12, 42.5), line(.lateralRaise, 3, 15, 7.5), line(.pushUp, 3, 15)]),
            Plan(name: "Pull day", items: [line(.pullUp, 4, 8), line(.barbellRow, 4, 10, 50), line(.bicepsCurl, 3, 12, 12.5)]),
            Plan(name: "Legs", items: [line(.squat, 5, 5, 80), line(.romanianDeadlift, 3, 10, 60)]),
        ]
    }

    private static func workouts(midnight: Int64) -> [WorkoutPart] {
        let minute: Int64 = 60_000
        let bench = Double(Exercise.benchPress.rawValue), pull = Double(Exercise.latPulldown.rawValue)
        let squat = Double(Exercise.squat.rawValue), push = Double(Exercise.pushUp.rawValue)
        // Days ago, starting minute, kind, calories, average and highest heart rate, minutes per zone,
        // and the sets: reps, exercise, kilograms
        let list: [(Int64, Int64, Workout.Kind, Double, Double, Double, [Double], [[Double]])] = [
            (0, 7 * 60, .strength, 342, 128, 164, [9, 14, 16, 7, 2],
             [[12, bench, 60], [10, bench, 62.5], [8, bench, 65], [12, pull, 45], [10, pull, 50], [15, push, 0]]),
            (1, 18 * 60, .treadmill, 288, 142, 171, [3, 6, 12, 9, 1], []),
            (3, 7 * 60 + 10, .strength, 310, 124, 158, [12, 15, 13, 4, 0], [[12, bench, 57.5], [10, bench, 60], [12, squat, 70], [10, squat, 75]]),
            (4, 19 * 60, .walk, 164, 104, 121, [22, 13, 0, 0, 0], []),
            (6, 7 * 60, .hiit, 275, 151, 182, [2, 4, 6, 8, 4], []),
            (8, 7 * 60, .strength, 298, 121, 155, [14, 15, 11, 3, 0], [[12, bench, 55], [10, bench, 57.5], [12, pull, 42.5], [10, pull, 45]]),
            (10, 18 * 60, .bike, 240, 132, 160, [5, 10, 12, 3, 0], []),
            (12, 7 * 60, .strength, 305, 125, 159, [12, 14, 12, 4, 0], [[12, bench, 52.5], [10, bench, 55], [12, squat, 65]]),
        ]
        return list.flatMap { day, at, kind, calories, average, highest, zones, sets -> [WorkoutPart] in
            let start = midnight - day * 24 * 60 * minute + at * minute
            let seconds = zones.reduce(0, +) * 60
            let end = start + Int64(seconds * 1000) + 2 * minute
            func part(_ field: WorkoutPart.Field, _ value: Double, _ later: Int64 = 0) -> WorkoutPart {
                WorkoutPart(field: field, startMs: start + later, endMs: end, value: value)
            }
            var load = 0.0
            for (i, minutes) in zones.enumerated() { load += Double(i + 1) * minutes }
            let fields: [WorkoutPart.Field] = [.zone1, .zone2, .zone3, .zone4, .zone5]
            var parts = [part(.kind, Double(kind.rawValue)), part(.seconds, seconds), part(.calories, calories),
                         part(.averageHeartRate, average), part(.maxHeartRate, highest), part(.load, load)]
            for (field, minutes) in zip(fields, zones) where minutes > 0 { parts.append(part(field, minutes * 60)) }
            for (i, set) in sets.enumerated() {
                parts.append(part(.set, set[0], Int64(i)))
                parts.append(part(.exercise, set[1], Int64(i)))
                if set[2] > 0 { parts.append(part(.weight, set[2], Int64(i))) }
            }
            return parts
        }
    }
}
#endif
