import Foundation

/// One thing about a workout. The watch sends a workout as several records with the same end, and
/// leaves out what is zero. Mirrors HealthRecord.kt in the watch app.
struct WorkoutPart: Equatable {
    enum Field: UInt8 {
        case kind = 32, seconds, calories, averageHeartRate, maxHeartRate, load
        case zone1 = 41, zone2, zone3, zone4, zone5
        /// The reps of one set. Each starts a millisecond after the one before.
        case set = 48
        /// What the set with the same start was of (the place in Exercise), and its weight in kilograms.
        /// Left out when not noted, or for the body's own weight.
        case exercise, weight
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

/// In the order of Exercise in the watch app's Workout.kt, counted from 1. New ones go at the end there.
enum Exercise: Int, CaseIterable {
    case benchPress = 1, inclinePress, chestFly, pushUp, dip, pullUp, latPulldown, barbellRow, seatedRow, deadlift
    case squat, legPress, lunge, legExtension, legCurl, romanianDeadlift, hipThrust, calfRaise
    case shoulderPress, lateralRaise, facePull, shrug, bicepsCurl, hammerCurl, tricepsPushdown, skullCrusher
    case crunch, legRaise, other

    static let titles = [
        "Bench press", "Incline press", "Chest fly", "Push-up", "Dip", "Pull-up", "Lat pulldown", "Barbell row", "Seated row",
        "Deadlift", "Squat", "Leg press", "Lunge", "Leg extension", "Leg curl", "Romanian deadlift", "Hip thrust", "Calf raise",
        "Shoulder press", "Lateral raise", "Face pull", "Shrug", "Biceps curl", "Hammer curl", "Triceps pushdown", "Skull crusher",
        "Crunch", "Leg raise", "Other exercise",
    ]

    var title: String { Self.titles[rawValue - 1] }

    /// A newer watch app may know exercises this app doesn't have a name for yet.
    static func title(_ number: Int) -> String { Exercise(rawValue: number)?.title ?? "Exercise \(number)" }

    /// By muscle, as the watch's own picker groups them (Muscle in its Workout.kt).
    static let groups: [(name: String, exercises: [Exercise])] = [
        ("Chest", [.benchPress, .inclinePress, .chestFly, .pushUp, .dip]),
        ("Back", [.pullUp, .latPulldown, .barbellRow, .seatedRow, .deadlift]),
        ("Legs", [.squat, .legPress, .lunge, .legExtension, .legCurl, .romanianDeadlift, .hipThrust, .calfRaise]),
        ("Shoulders", [.shoulderPress, .lateralRaise, .facePull, .shrug]),
        ("Arms", [.bicepsCurl, .hammerCurl, .tricepsPushdown, .skullCrusher]),
        ("Core", [.crunch, .legRaise]),
        (otherGroup, [.other]),
    ]

    /// The group for what fits none of the others.
    static let otherGroup = "Other"

    /// The name of the group an exercise is in. Nil for one this app has no name for yet.
    static func muscle(_ number: Int) -> String? {
        guard let exercise = Exercise(rawValue: number) else { return nil }
        return groups.first { $0.exercises.contains(exercise) }?.name
    }

    /// What is added when the weight goes up: the big leg and back lifts take a bigger step.
    static func step(_ number: Int) -> Double {
        switch Exercise(rawValue: number) {
        case .squat, .deadlift, .legPress, .romanianDeadlift, .hipThrust: 5
        default: 2.5
        }
    }
}

/// One set of a strength workout.
struct WorkoutSet: Hashable {
    let reps: Int
    /// The place in the watch's list of exercises, counted from 1. Nil when it wasn't noted.
    var exercise: Int?
    /// Nil for the body's own weight, or when it wasn't noted.
    var kg: Double?

    /// "60 kg × 12", or "12 reps" without a weight.
    var text: String {
        if let kg { return "\(Strength.kilograms(kg)) kg × \(reps)" }
        return reps == 1 ? "1 rep" : "\(reps) reps"
    }

    /// Kilograms times reps: what was moved.
    var volume: Double { (kg ?? 0) * Double(reps) }

    /// What one rep could be done with, by Epley's rule of thumb. It gets unsure with many reps, so
    /// sets of more than twelve count as twelve. Nil without a weight.
    var oneRepMax: Double? {
        guard let kg else { return nil }
        return reps <= 1 ? kg : kg * (1 + Double(min(reps, 12)) / 30)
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
    let sets: [WorkoutSet]

    var id: Int64 { endMs }
    var start: Date { Date(timeIntervalSince1970: Double(startMs) / 1000) }
    var end: Date { Date(timeIntervalSince1970: Double(endMs) / 1000) }
    var effort: Double { Effort.score(load: load) }
    var reps: [Int] { sets.map(\.reps) }

    /// The sets of each exercise, in the order they were first done. Sets without one come as nil.
    var setsByExercise: [(exercise: Int?, sets: [WorkoutSet])] {
        var order: [Int?] = []
        var groups: [Int?: [WorkoutSet]] = [:]
        for set in sets {
            if groups[set.exercise] == nil { order.append(set.exercise) }
            groups[set.exercise, default: []].append(set)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }

    /// Newest first. A workout whose first part hasn't come yet is left out.
    static func assemble(_ parts: [WorkoutPart]) -> [Workout] {
        Dictionary(grouping: parts, by: \.endMs).values.compactMap { group -> Workout? in
            guard let first = group.first(where: { $0.field == .kind }) else { return nil }
            func value(_ field: WorkoutPart.Field) -> Double? { group.first { $0.field == field }?.value }
            // What belongs to one set has the same start
            let ofSets = Dictionary(grouping: group.filter { [.set, .exercise, .weight].contains($0.field) }, by: \.startMs)
            let sets = ofSets.keys.sorted().compactMap { start -> WorkoutSet? in
                let about = ofSets[start] ?? []
                guard let reps = about.first(where: { $0.field == .set }) else { return nil }
                return WorkoutSet(
                    reps: Int(reps.value),
                    exercise: about.first { $0.field == .exercise }.map { Int($0.value) },
                    kg: about.first { $0.field == .weight }?.value)
            }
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
                sets: sets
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

/// A day's effort and what it is made of: the workouts that started on the day, and what the heart did
/// outside them, which the watch counts (DayLoad in its app) and sends as a day's total. The loads add
/// up, not the scores.
struct DayEffort: Equatable, Identifiable {
    let day: Date
    let workouts: Double
    /// Nil for a day the watch sent none: its app was older, or the heart rate never got high enough.
    let other: Double?

    init(day: Date, workouts: Double, other: Double? = nil) {
        self.day = day
        self.workouts = workouts
        self.other = other
    }

    init(day: Date, store: ReadingStore, workouts: [Workout], calendar: Calendar = .current) {
        self.init(
            day: day,
            workouts: workouts.filter { calendar.isDate($0.start, inSameDayAs: day) }.reduce(0) { $0 + $1.load },
            other: store.dayTotal(.load, on: day, calendar: calendar))
    }

    var id: Date { day }
    var load: Double { workouts + (other ?? 0) }
    var score: Double { Effort.score(load: load) }
    /// How much of the effort the workouts were, 0 to 1.
    var workoutShare: Double { load > 0 ? workouts / load : 0 }
    /// The part of the score to draw as the workouts'. Smaller than the workouts' own effort would be:
    /// the scale gets harder to climb, so the parts of a day don't add up to more than the day.
    var workoutPart: Double { score * workoutShare }
}

/// How much effort suits a day. With a low recovery there is nothing to reach, only a top to stay
/// under. A rule of thumb of our own, with the same numbers as Effort.target in the watch app.
struct EffortTarget: Equatable {
    let from, to: Double

    init(from: Double, to: Double) {
        self.from = from
        self.to = to
    }

    /// For a day that counts whole, it is what used to be asked of the workouts alone with an ordinary
    /// day's moving about added, taken as an hour in the lowest zone. A watch app from before that
    /// counts only workouts, and is asked for less.
    init(recovery: Int, wholeDay: Bool) {
        switch (recovery, wholeDay) {
        case (67..., true): self.init(from: 13, to: 16)
        case (34..., true): self.init(from: 10, to: 13)
        case (_, true): self.init(from: 0, to: 10)
        case (67..., false): self.init(from: 10, to: 14)
        case (34..., false): self.init(from: 6, to: 10)
        case (_, false): self.init(from: 0, to: 6)
        }
    }

    var text: String { from <= 0 ? "Keep effort under \(Int(to))" : "Aim for effort \(Int(from)) to \(Int(to))" }

    /// How today's effort stands against it.
    func verdict(_ effort: Double) -> String {
        if effort >= to { return from <= 0 ? "That's enough for today." : "That's plenty for today." }
        if from <= 0 { return "\(text) today." }
        return effort >= from ? "Target reached." : "\(text) today."
    }
}

/// What the sets with a name add up to, for one exercise.
struct Lift: Identifiable {
    struct Session: Identifiable {
        let start: Date
        let sets: [WorkoutSet]

        var id: Date { start }
        /// The heaviest set, and of those with the same weight the one with the most reps.
        var best: WorkoutSet {
            sets.max { ($0.kg ?? 0, $0.reps) < ($1.kg ?? 0, $1.reps) } ?? sets[0]
        }
        var volume: Double { sets.reduce(0) { $0 + $1.volume } }
        var oneRepMax: Double? { sets.compactMap(\.oneRepMax).max() }
    }

    /// The place in the watch's list of exercises, counted from 1.
    let exercise: Int
    /// One for each workout it was done in, oldest first. Never empty.
    let sessions: [Session]

    var id: Int { exercise }
    var title: String { Exercise.title(exercise) }
    var last: Session { sessions[sessions.count - 1] }
    /// The best set there has been, and when.
    var best: (set: WorkoutSet, day: Date) {
        let session = sessions.max { ($0.best.kg ?? 0, $0.best.reps) < ($1.best.kg ?? 0, $1.best.reps) } ?? last
        return (session.best, session.start)
    }
    var oneRepMax: Double? { sessions.compactMap(\.oneRepMax).max() }
    /// The last session's best set beat every one before it.
    var isNewBest: Bool {
        guard sessions.count > 1 else { return false }
        let before = sessions.dropLast().map { ($0.best.kg ?? 0, $0.best.reps) }.max { $0 < $1 }!
        return (last.best.kg ?? 0, last.best.reps) > before
    }
}

/// What to try for an exercise the next time.
struct NextSet: Equatable {
    /// Nil for the body's own weight.
    let kg: Double?
    let reps: Int
    /// More weight than the last time.
    let heavier: Bool

    /// "62.5 kg × 10", or "13 reps" without a weight.
    var text: String { WorkoutSet(reps: reps, exercise: nil, kg: kg).text }
}

/// When to add weight: a rule of thumb known as double progression, and the same one the watch app
/// uses (Progress in its workout package). Once every set at the heaviest weight of the last time
/// reached the reps to aim for, the weight goes up a step. Until then it stays, and the reps are what
/// to work on. Without a weight it is one rep more than the best set.
enum Progression {
    /// The reps to aim for where no plan says.
    static let usualReps = 10

    /// `sets` are the exercise's sets of the last workout it was done in. `goalReps` is what a plan asks for.
    static func next(exercise: Int, last sets: [WorkoutSet], goalReps: Int? = nil) -> NextSet? {
        guard let most = sets.map(\.reps).max() else { return nil }
        let goal = max(goalReps ?? usualReps, 1)
        guard let top = sets.compactMap(\.kg).max() else {
            return NextSet(kg: nil, reps: min(most + 1, PlanCode.maxReps), heavier: false)
        }
        if sets.filter({ $0.kg == top }).allSatisfy({ $0.reps >= goal }) {
            return NextSet(kg: min(top + Exercise.step(exercise), PlanCode.maxKg), reps: goal, heavier: true)
        }
        return NextSet(kg: top, reps: goal, heavier: false)
    }

    /// Why, in a sentence.
    static func reason(_ next: NextSet, last sets: [WorkoutSet]) -> String {
        guard let kg = next.kg else { return "One rep more than your best set the last time." }
        if next.heavier {
            let was = sets.compactMap(\.kg).max() ?? kg
            return "Every set at \(Strength.kilograms(was)) kg reached \(next.reps) reps the last time, so it is time for more weight."
        }
        return "Stay at \(Strength.kilograms(kg)) kg until every set at that weight reaches \(next.reps) reps. Then add weight."
    }
}

enum Strength {
    /// The exercises there are sets of, the one done most recently first.
    static func lifts(_ workouts: [Workout]) -> [Lift] {
        var sessions: [Int: [Lift.Session]] = [:]
        for workout in workouts.sorted(by: { $0.startMs < $1.startMs }) {
            for (exercise, sets) in workout.setsByExercise {
                guard let exercise else { continue }
                sessions[exercise, default: []].append(Lift.Session(start: workout.start, sets: sets))
            }
        }
        return sessions.map { Lift(exercise: $0.key, sessions: $0.value) }
            .sorted { ($0.last.start, $1.exercise) > ($1.last.start, $0.exercise) }
    }

    /// 60.0 is "60" and 62.5 stays "62.5".
    static func kilograms(_ kg: Double) -> String {
        kg.rounded() == kg ? String(Int(kg)) : String(format: "%.1f", kg)
    }
}
