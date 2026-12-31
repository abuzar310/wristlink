import Foundation

/// One thing about a workout. The watch sends a workout as several records with the same end, and
/// leaves out what is zero. Mirrors HealthRecord.kt in the watch app.
struct WorkoutPart: Equatable {
    enum Field: UInt8 {
        case kind = 32, seconds, calories, averageHeartRate, maxHeartRate, load
        case zone1 = 41, zone2, zone3, zone4, zone5
        /// The reps of one set. Each starts a millisecond after the one before.
        case set = 48
    }

    var field: Field
    var startMs: Int64
    var endMs: Int64
    var value: Double

    init(field: Field, startMs: Int64, endMs: Int64, value: Double) {
        self.field = field
        self.startMs = startMs
        self.endMs = endMs
        self.value = value
    }

    /// Nil for another kind of record.
    init?(_ r: Record) {
        guard let field = Field(rawValue: r.type) else { return nil }
        self.init(field: field, startMs: r.startMs, endMs: r.endMs, value: r.value)
    }
}

struct Workout: Identifiable, Hashable {
    /// In the order of WorkoutKind in the watch app.
    enum Kind: Int {
        case strength = 1, treadmill, walk, bike, hiit, other
    }

    let kind: Kind
    let startMs, endMs: Int64
    /// Without the pauses.
    let seconds: Double
    let calories, averageHeartRate, maxHeartRate: Double?
    let load: Double
    /// Seconds in heart rate zones 1 to 5.
    let zones: [Double]
    let reps: [Int]

    var id: Int64 { endMs }
    var start: Date { Date(timeIntervalSince1970: Double(startMs) / 1000) }
    var end: Date { Date(timeIntervalSince1970: Double(endMs) / 1000) }
    var effort: Double { Effort.score(load: load) }

    /// Newest first. A workout whose first part hasn't come yet is left out.
    static func assemble(_ parts: [WorkoutPart]) -> [Workout] {
        Dictionary(grouping: parts, by: \.endMs).values.compactMap { group -> Workout? in
            guard let first = group.first(where: { $0.field == .kind }) else { return nil }
            func value(_ field: WorkoutPart.Field) -> Double? { group.first { $0.field == field }?.value }
            return Workout(
                kind: Kind(rawValue: Int(first.value)) ?? .other,
                startMs: first.startMs,
                endMs: first.endMs,
                seconds: value(.seconds) ?? 0,
                calories: value(.calories),
                averageHeartRate: value(.averageHeartRate),
                maxHeartRate: value(.maxHeartRate),
                load: value(.load) ?? 0,
                zones: [.zone1, .zone2, .zone3, .zone4, .zone5].map { value($0) ?? 0 },
                reps: group.filter { $0.field == .set }.sorted { $0.startMs < $1.startMs }.map { Int($0.value) }
            )
        }
        .sorted { $0.startMs > $1.startMs }
    }
}

/// The same scale as Effort in the watch app's Workout.kt: 0 to 21, harder to climb the higher it is.
enum Effort {
    static let max = 21.0
    static let zoneNames = ["Warm up", "Fat burn", "Cardio", "Hard", "Peak"]

    static func score(load: Double) -> Double { max * (1 - exp(-load / 220)) }
}
