import Foundation

/// "48 min" or "1 hr 12 min".
func duration(_ seconds: Double) -> String {
    let minutes = Int((seconds / 60).rounded())
    if minutes == 0 && seconds > 0 { return "\(Int(seconds)) sec" }
    if minutes < 60 { return "\(minutes) min" }
    return minutes % 60 == 0 ? "\(minutes / 60) hr" : "\(minutes / 60) hr \(minutes % 60) min"
}

/// A calendar week of what the watch recorded, to read by itself or against the week before. All of
/// it is worked out on this iPhone from what is stored here. Nothing is sent anywhere.
struct WeekReport {
    struct Day: Identifiable {
        let day: Date
        /// Over by the time the report was made. What builds up through a day (steps, calories, effort)
        /// is only averaged over finished days.
        let finished: Bool
        let effort: DayEffort
        /// Of the night that ended on this day.
        let recovery: Int?
        let resting: Double?
        let hoursAsleep: Double?
        let steps: Double
        let calories: Double?

        var id: Date { day }
    }

    /// What a group of muscles was given in the week.
    struct Muscle: Identifiable, Equatable {
        let name: String
        let sets: Int
        /// Kilograms times reps.
        let volume: Double

        var id: String { name }
    }

    /// An exercise whose best set of the week beat every set before the week.
    struct Best: Identifiable, Equatable {
        let exercise: Int
        let set: WorkoutSet

        var id: Int { exercise }
    }

    let start: Date
    /// The first moment of the week after.
    let end: Date
    /// The week had ended when the report was made. A week that is still running isn't set against a whole one.
    let isOver: Bool
    /// The watch app counts what the heart does outside workouts towards a day's effort.
    let wholeDay: Bool
    /// The days that have begun, oldest first: seven once the week is over.
    let days: [Day]
    /// Those that started in the week, oldest first.
    let workouts: [Workout]
    /// The groups with a set, the one with the most first.
    let muscles: [Muscle]
    /// The groups without one.
    let untrained: [String]
    let bests: [Best]

    /// The first moment of the week a day is in, as this iPhone's calendar has its weeks.
    static func firstDay(of date: Date, calendar: Calendar = .current) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    /// A week and the one before it. `back` is 0 for the week that is running and 1 for the last one that ended.
    static func pair(back: Int, store: ReadingStore, now: Date = .now, calendar: Calendar = .current) -> (week: WeekReport, before: WeekReport) {
        let running = firstDay(of: now, calendar: calendar)
        let from = calendar.date(byAdding: .day, value: -7 * back, to: running) ?? running
        let earlier = calendar.date(byAdding: .day, value: -7, to: from) ?? from
        let workouts = store.workouts()
        let reach = (calendar.dateComponents([.day], from: earlier, to: calendar.startOfDay(for: now)).day ?? 20) + 1
        let recoveries = Recovery.history(days: max(reach, 1), store: store, now: now, calendar: calendar)
        return (WeekReport(start: from, store: store, workouts: workouts, recoveries: recoveries, now: now, calendar: calendar),
                WeekReport(start: earlier, store: store, workouts: workouts, recoveries: recoveries, now: now, calendar: calendar))
    }

    /// `workouts` are all there are, and `recoveries` have to reach back to the week's first day.
    init(start: Date, store: ReadingStore, workouts all: [Workout], recoveries: [Recovery], now: Date = .now, calendar: Calendar = .current) {
        self.start = start
        let end = calendar.date(byAdding: .day, value: 7, to: start) ?? start.addingTimeInterval(7 * 86_400)
        self.end = end
        isOver = end <= now
        wholeDay = store.countsWholeDays
        days = (0..<7).compactMap { offset -> Day? in
            guard let day = calendar.date(byAdding: .day, value: offset, to: start), day <= now,
                  let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            let night = recoveries.first { calendar.isDate($0.day, inSameDayAs: day) }
            return Day(
                day: day, finished: next <= now,
                effort: DayEffort(day: day, store: store, workouts: all, calendar: calendar),
                recovery: night?.score, resting: night?.resting, hoursAsleep: night?.hoursAsleep,
                steps: store.total(.steps, in: DateInterval(start: day, end: next)),
                calories: store.dayTotal(.calories, on: day, calendar: calendar))
        }
        let inWeek = all.filter { $0.start >= start && $0.start < end }.sorted { $0.startMs < $1.startMs }
        workouts = inWeek

        var sets: [String: Int] = [:]
        var volume: [String: Double] = [:]
        for workout in inWeek {
            for set in workout.sets {
                guard let number = set.exercise, let muscle = Exercise.muscle(number) else { continue }
                sets[muscle, default: 0] += 1
                volume[muscle, default: 0] += set.volume
            }
        }
        let names = Exercise.groups.map(\.name)
        var found: [Muscle] = []
        for name in names {
            if let count = sets[name] { found.append(Muscle(name: name, sets: count, volume: volume[name] ?? 0)) }
        }
        // Sorting keeps the order of the list for groups with as many sets
        muscles = found.enumerated().sorted { ($1.element.sets, $0.offset) < ($0.element.sets, $1.offset) }.map(\.element)
        untrained = names.filter { $0 != Exercise.otherGroup && sets[$0] == nil }

        let earlier = Strength.lifts(all.filter { $0.start < start })
        var beaten: [Best] = []
        for lift in Strength.lifts(inWeek).sorted(by: { $0.exercise < $1.exercise }) {
            guard let old = earlier.first(where: { $0.exercise == lift.exercise })?.best.set else { continue }
            let new = lift.best.set
            if (new.kg ?? 0, new.reps) > (old.kg ?? 0, old.reps) { beaten.append(Best(exercise: lift.exercise, set: new)) }
        }
        bests = beaten
    }

    // MARK: What it adds up to

    var finished: [Day] { days.filter(\.finished) }
    var workoutSeconds: Double { workouts.reduce(0) { $0 + $1.seconds } }
    var workoutCalories: Double { workouts.reduce(0) { $0 + ($1.calories ?? 0) } }
    var sets: Int { muscles.reduce(0) { $0 + $1.sets } }
    var volume: Double { muscles.reduce(0) { $0 + $1.volume } }

    /// Of the finished days that had any.
    var averageEffort: Double? { Self.average(finished.filter { $0.effort.load > 0 }.map { $0.effort.score }) }
    var averageRecovery: Double? { Self.average(days.compactMap { $0.recovery.map { Double($0) } }) }
    var averageResting: Double? { Self.average(days.compactMap(\.resting)) }
    /// Hours a night, of the nights with any.
    var averageSleep: Double? { Self.average(days.compactMap(\.hoursAsleep)) }
    /// Of the finished days the watch counted any on.
    var averageSteps: Double? { Self.average(finished.map(\.steps).filter { $0 > 0 }) }
    var averageCalories: Double? { Self.average(finished.compactMap(\.calories)) }

    /// The finished days with a recovery score, set against what the score suggested: how many had an
    /// effort inside it (in the range to aim for, or under the top on a day to take easy), how many
    /// stayed under it, and how many went over.
    var target: (matched: Int, under: Int, over: Int, scored: Int) {
        var matched = 0, under = 0, over = 0
        for day in finished {
            guard let recovery = day.recovery else { continue }
            let wanted = EffortTarget(recovery: recovery, wholeDay: wholeDay)
            if day.effort.score > wanted.to {
                over += 1
            } else if day.effort.score < wanted.from {
                under += 1
            } else {
                matched += 1
            }
        }
        return (matched, under, over, matched + under + over)
    }

    func daysReaching(steps goal: Double) -> Int { goal > 0 ? days.filter { $0.steps >= goal }.count : 0 }

    private static func average(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    // MARK: In words

    /// The week in a few plain sentences. A week that is still running is told as far as it has come,
    /// and only a finished one is set against the week before.
    func words(before: WeekReport?, stepsGoal: Double, sleepGoal: Double) -> [String] {
        var lines: [String] = []
        let earlier = isOver ? before : nil

        if workouts.isEmpty {
            lines.append(isOver ? "No workouts were recorded." : "No workouts yet.")
        } else {
            var line = "\(Self.count(workouts.count, "workout"))\(isOver ? "" : " so far"), \(duration(workoutSeconds)) in all"
            if let earlier {
                let more = workouts.count - earlier.workouts.count
                line += more == 0 ? ", as many as the week before" : ", \(abs(more)) \(more > 0 ? "more" : "fewer") than the week before"
            }
            lines.append(line + ".")
        }

        let aim = target
        if aim.scored >= 2 {
            var line = "Your effort matched what your recovery suggested on \(aim.matched) of \(aim.scored) days"
            var beside: [String] = []
            if aim.under > 0 { beside.append("under on \(aim.under)") }
            if aim.over > 0 { beside.append("over on \(aim.over)") }
            if !beside.isEmpty { line += ": " + Self.list(beside) }
            lines.append(line + ".")
        }

        if let sleep = averageSleep {
            var line = "Sleep averaged \(duration(sleep * 3600)) a night"
            if let was = earlier?.averageSleep {
                let minutes = Int(((sleep - was) * 60).rounded())
                if abs(minutes) >= 10 { line += ", \(duration(Double(abs(minutes)) * 60)) \(minutes > 0 ? "more" : "less") than the week before" }
            }
            line += "."
            if sleepGoal - sleep >= 0.5 { line += " Your goal is \(duration(sleepGoal * 3600))." }
            lines.append(line)
        }

        if let recovery = averageRecovery {
            var line = "Recovery averaged \(Int(recovery.rounded()))%"
            if let was = earlier?.averageRecovery, abs(recovery - was) >= 3 {
                line += ", \(recovery > was ? "up" : "down") from \(Int(was.rounded()))%"
            }
            lines.append(line + ".")
        }

        if let resting = averageResting, let was = earlier?.averageResting, abs(resting - was) >= 1.5 {
            let beats = Int(abs(resting - was).rounded())
            lines.append("Your resting heart rate averaged \(Int(resting.rounded())) bpm, \(Self.count(beats, "beat")) \(resting < was ? "lower" : "higher") than the week before.")
        }

        if let steps = averageSteps {
            var line = "\(Int(steps.rounded()).formatted()) steps a day on average"
            let reached = daysReaching(steps: stepsGoal)
            if reached > 0 { line += ", with your goal reached on \(Self.count(reached, "day"))" }
            lines.append(line + ".")
        }

        if !bests.isEmpty {
            let named = bests.prefix(3).map { "\(Exercise.title($0.exercise)) \($0.set.text)" }
            lines.append("\(bests.count == 1 ? "New best" : "New bests"): \(Self.list(named))\(bests.count > 3 ? " and more" : "").")
        }
        if sets > 0, !untrained.isEmpty {
            lines.append("No sets\(isOver ? "" : " yet") for \(Self.list(untrained.map { $0.lowercased() })).")
        }
        return lines
    }

    /// "1 workout", "3 workouts"
    static func count(_ number: Int, _ thing: String) -> String { number == 1 ? "1 \(thing)" : "\(number) \(thing)s" }

    /// "legs", "legs and core", "legs, arms and core"
    static func list(_ items: [String]) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
    }
}
