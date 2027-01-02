// Plain swiftc checks of the parts that need no phone; see run.sh.
import Foundation

func check(_ ok: Bool, _ what: String) {
    print(ok ? "ok    \(what)" : "FAIL  \(what)")
    if !ok { exit(1) }
}

func bytes(_ hex: String) -> Data {
    var data = Data()
    var i = hex.startIndex
    while i < hex.endIndex {
        let j = hex.index(i, offsetBy: 2)
        data.append(UInt8(hex[i..<j], radix: 16)!)
        i = j
    }
    return data
}

@main
struct Checks {
    static func main() throws {
        // The same bytes as HealthLinkTest.kt in the watch app. Change both together.
        let records = "100701004668699b010000004668699b0100000000914202004668699b010000e0d96c699b0100000080a043"
        let end = "1107020006601874"
        let expected = [
            Reading(kind: .heartRate, startMs: 1_767_000_000_000, endMs: 1_767_000_000_000, value: 72.5),
            Reading(kind: .steps, startMs: 1_767_000_000_000, endMs: 1_767_000_300_000, value: 321),
        ]
        var a = FrameAssembler()
        check(a.add(bytes(records)) == nil, "records alone are not a batch yet")
        check(a.add(bytes(end)) == .batch(id: 7, count: 2, readings: expected, parts: [], totals: []), "the watch's bytes decode")
        _ = a.add(bytes(records))
        check(a.add(bytes("1107020006601875")) == .damaged, "a wrong checksum is noticed")
        check(a.add(bytes(end)) == .damaged, "an end without its records is noticed")
        check(a.add(bytes("1208")) == .empty, "nothing waiting")
        check(a.add(bytes("1308")) == .hint, "new readings waiting")
        check(LinkProtocol.pull(maxFrame: 182) == Data([1, 182, 0, 52]), "pull")
        check(LinkProtocol.pull(maxFrame: 9000) == Data([1, 0, 2, 52]), "pull is capped at 512")
        check(LinkProtocol.ack(batch: 7, count: 258) == Data([2, 7, 2, 1]), "ack")

        check(LinkProtocol.score(percent: 74, day: 20_454) == Data([3, 74, 0xE6, 0x4F, 0, 0]), "score")

        // Also in HealthLinkTest.kt
        let workoutBytes = "100920004668699b01000040bd83699b0100000000803f21004668699b01000040bd83699b0100000080d44422004668699b01000040bd83699b0100000080544323004668699b01000040bd83699b0100000000004325004668699b0100004"
            + "0bd83699b0100000000c84129004668699b01000040bd83699b010000000016442b004668699b01000040bd83699b0100000000964330004668699b01000040bd83699b0100000000404130014668699b01000040bd83699b01000000002041"
        _ = a.add(bytes(workoutBytes))
        guard case .batch(9, 9, let none, let parts, _)? = a.add(bytes("110909003cb0db32")) else {
            return check(false, "a workout's bytes decode")
        }
        check(none.isEmpty && parts.count == 9, "a workout's bytes decode")
        let gym = ReadingStore()
        try gym.add([], parts: Array(parts.dropFirst()))
        check(gym.workouts().isEmpty, "half a workout waits for the rest")
        try gym.add([], parts: parts)
        let workouts = gym.workouts()
        check(workouts.count == 1, "a workout sent twice is stored once")
        let w = workouts[0]
        check(w.kind == .strength && w.seconds == 1700 && w.calories == 212.5 && w.averageHeartRate == 128
              && w.maxHeartRate == nil && w.load == 25 && w.zones == [600, 0, 300, 0, 0] && w.reps == [12, 10], "the workout is whole")

        // What Apple Health is given: each workout once, the oldest first
        let dayBefore = w.startMs - 86_400_000
        try gym.add([], parts: [
            WorkoutPart(field: .kind, startMs: dayBefore, endMs: dayBefore + 1_200_000, value: 2),
            WorkoutPart(field: .kind, startMs: w.endMs + 60_000, endMs: w.endMs + 60_000, value: 3),
        ])
        let waitingForHealth = gym.workoutsNotInAppleHealth()
        check(waitingForHealth.map(\.kind) == [.treadmill, .strength] && waitingForHealth.last == w, "workouts wait for Apple Health, oldest first, and one without a length never goes")
        gym.markInAppleHealth(w)
        try gym.add([], parts: parts)
        check(gym.workoutsNotInAppleHealth().map(\.kind) == [.treadmill], "a workout saved there isn't offered again, even when the watch sends it twice")
        gym.markInAppleHealth(waitingForHealth[0])
        check(gym.workoutsNotInAppleHealth().isEmpty && gym.workouts().count == 3, "and the list stays as it was")

        try sets()
        try dayTotals()
        plans()
        effortTarget()
        try coach()
        try coachPlans()
        try recovery()
        progression()
        try week()
        liveWorkout()
        try file()

        let store = ReadingStore()
        try store.add(expected)
        try store.add(expected)
        let waiting = store.notInAppleHealth(kinds: Set(Reading.Kind.allCases), limit: 10)
        check(waiting.map(\.reading) == expected, "a batch sent twice is stored once")
        store.markInAppleHealth(waiting.map(\.id))
        check(store.notInAppleHealth(kinds: Set(Reading.Kind.allCases), limit: 10).isEmpty, "marked as saved in Apple Health")
        let day = DateInterval(start: expected[0].start.addingTimeInterval(-60), duration: 3600)
        check(store.total(.steps, in: day) == 321, "steps total")
        check(store.readings(.heartRate, in: day).first?.value == 72.5, "heart rate list")

        let later = expected[0].start.addingTimeInterval(2 * 3600)
        let first = store.takeForShortcuts(.steps, now: later)
        check(first.count == 1 && first[0].value == 321, "Shortcuts gets the finished hour")
        check(store.takeForShortcuts(.steps, now: later).isEmpty, "and gets it only once")
        check(store.takeForShortcuts(.heartRate, now: expected[0].start.addingTimeInterval(60)).isEmpty, "an unfinished period waits")
        print("All checks passed")
    }

    /// The same bytes as in HealthLinkTest.kt.
    static func sets() throws {
        let frame = "100320004668699b01000040bd83699b0100000000803f21004668699b01000040bd83699b0100000080d44430004668699b01000040bd83699b0100000000404131004668699b01000040bd83699b0100000000803f32004668699b01000040bd83699b01000000007042300146"
            + "68699b01000040bd83699b0100000000204131014668699b01000040bd83699b0100000000803f32014668699b01000040bd83699b01000000007a4230024668699b01000040bd83699b0100000000704131024668699b01000040bd83699b01000000008040"
        var a = FrameAssembler()
        _ = a.add(bytes(frame))
        guard case .batch(3, 10, _, let parts, _)? = a.add(bytes("11030a0045358663")) else {
            return check(false, "sets with an exercise and a weight decode")
        }
        check(parts.count == 10, "sets with an exercise and a weight decode")
        let named = [WorkoutSet(reps: 12, exercise: 1, kg: 60), WorkoutSet(reps: 10, exercise: 1, kg: 62.5), WorkoutSet(reps: 15, exercise: 4)]
        // An app that knows only the reps gets those first, and the rest once it's updated
        let gym = ReadingStore()
        try gym.add([], parts: parts.filter { $0.field.rawValue <= WorkoutPart.Field.set.rawValue })
        check(gym.workouts().first?.sets == [WorkoutSet(reps: 12), WorkoutSet(reps: 10), WorkoutSet(reps: 15)], "reps alone make sets")
        try gym.add([], parts: parts)
        let w = gym.workouts()
        check(w.count == 1 && w[0].sets == named && w[0].reps == [12, 10, 15], "the exercise and the weight join their set")
        check(named.map(\.text) == ["60 kg × 12", "62.5 kg × 10", "15 reps"], "sets read with their weight")
        let groups = w[0].setsByExercise
        check(groups.count == 2 && groups[0].exercise == 1 && groups[0].sets.count == 2 && groups[1].exercise == 4, "sets go by exercise")

        // The same list, in the same order, as Exercise in the watch app (EffortTest.kt)
        check(Exercise.titles.joined(separator: ",") == "Bench press,Incline press,Chest fly,Push-up,Dip,Pull-up,Lat pulldown,Barbell row,Seated row,Deadlift,Squat,Leg press,Lunge,Leg extension,Leg curl,Romanian deadlift,Hip thrust,Calf raise,Shoulder press,Lateral raise,Face pull,Shrug,Biceps curl,Hammer curl,Triceps pushdown,Skull crusher,Crunch,Leg raise,Other exercise"
              && Exercise.allCases.count == Exercise.titles.count && Exercise.pushUp.rawValue == 4 && Exercise.other.rawValue == 29,
              "the exercises are the watch's")
        check(Exercise.title(4) == "Push-up" && Exercise.title(77) == "Exercise 77", "an exercise this app doesn't know still shows")

        func workout(_ day: Int, _ sets: [WorkoutSet]) -> Workout {
            let start = Int64(1_767_000_000_000) + Int64(day) * 86_400_000
            return Workout(kind: .strength, startMs: start, endMs: start + 1, seconds: 1, calories: nil, averageHeartRate: nil,
                           maxHeartRate: nil, load: 0, zones: [0, 0, 0, 0, 0], sets: sets)
        }
        let lifts = Strength.lifts([
            workout(0, [WorkoutSet(reps: 12, exercise: 1, kg: 55), WorkoutSet(reps: 10, exercise: 1, kg: 60), WorkoutSet(reps: 20, exercise: 4)]),
            workout(2, [WorkoutSet(reps: 8, exercise: 1, kg: 65), WorkoutSet(reps: 12, exercise: 1, kg: 60), WorkoutSet(reps: 9)]),
            workout(1, [WorkoutSet(reps: 18, exercise: 4)]),
        ])
        check(lifts.map(\.exercise) == [1, 4], "the exercise done last comes first, and sets without a name aren't lifts")
        let bench = lifts[0]
        check(bench.sessions.count == 2 && bench.best.set == WorkoutSet(reps: 8, exercise: 1, kg: 65) && bench.isNewBest, "a heavier set is a new best")
        check(bench.last.volume == 65 * 8 + 60 * 12 && bench.oneRepMax == 60 * (1 + 12.0 / 30), "volume and the one rep estimate")
        check(lifts[1].best.set.reps == 20 && !lifts[1].isNewBest && lifts[1].oneRepMax == nil, "without a weight the reps count")
        check(WorkoutSet(reps: 1, kg: 100).oneRepMax == 100 && WorkoutSet(reps: 30, kg: 50).oneRepMax == 70, "one rep is the weight itself, and many reps count as twelve")
    }

    /// The same bytes as in the watch app's HealthLinkTest.kt. Change both together.
    static func liveWorkout() {
        check(LinkProtocol.live(seconds: 45) == Data([6, 45]) && LinkProtocol.live(seconds: 0) == Data([6, 0])
              && LinkProtocol.live(seconds: 900) == Data([6, 255]), "asking for the workout as it goes, and to stop")
        var a = FrameAssembler()
        guard case .live(let going?)? = a.add(bytes("15020192038e070000d4004a650480abc30d10")) else {
            return check(false, "a workout as it goes decodes")
        }
        check(going.phase == .going && going.kind == .strength && going.heartRate == 146 && going.zone == 3 && going.seconds == 1934
              && going.calories == 212 && going.effort == 7.4 && going.dayEffort == 10.1 && going.sets == 4
              && going.averageHeartRate == 128 && going.maxHeartRate == 171 && going.limit == 195
              && going.target == EffortTarget(from: 13, to: 16), "a workout as it goes decodes")
        guard case .live(let paused?)? = a.add(bytes("15030100008e070000d4004a650480abc30d10")) else {
            return check(false, "a pause decodes")
        }
        check(paused.phase == .paused && paused.heartRate == nil && paused.zone == 0 && paused.seconds == 1934, "a pause has no heart rate")
        check(a.add(bytes("15" + String(repeating: "00", count: 18))) == .live(nil), "no workout is said as well")
        check(a.add(bytes("150201")) == nil, "a frame cut short is left alone")

        // It may come in the middle of a batch, and changes nothing about it
        _ = a.add(bytes("100701004668699b010000004668699b0100000000914202004668699b010000e0d96c699b0100000080a043"))
        _ = a.add(bytes("15020192038e070000d4004a650480abc30d10"))
        if case .batch(7, 2, _, _, _)? = a.add(bytes("1107020006601874")) {
            check(true, "the batch around it is whole")
        } else {
            check(false, "the batch around it is whole")
        }

        let said = Date(timeIntervalSince1970: 1_767_000_000)
        check(going.elapsed(at: said.addingTimeInterval(6.4), since: said) == 1940 && paused.elapsed(at: said.addingTimeInterval(60), since: said) == 1934
              && going.elapsed(at: said.addingTimeInterval(-5), since: said) == 1934, "the clock runs on between the watch's words, and stands still in a pause")
        check(LiveWorkout.clock(1934) == "32:14" && LiveWorkout.clock(5534) == "1:32:14" && LiveWorkout.clock(-3) == "0:00", "the time reads as on the watch")
    }

    /// The same cases as ProgressTest.kt in the watch app. Change both together.
    static func progression() {
        func set(_ kg: Double?, _ reps: Int) -> WorkoutSet { WorkoutSet(reps: reps, exercise: 1, kg: kg) }
        let tens = [set(60, 10), set(60, 10), set(60, 10)]
        check(Progression.next(exercise: 1, last: tens) == NextSet(kg: 62.5, reps: 10, heavier: true)
              && Progression.next(exercise: 1, last: tens)?.text == "62.5 kg × 10", "every set reached ten: more weight")
        check(Progression.next(exercise: 1, last: [set(62.5, 8), set(62.5, 7)]) == NextSet(kg: 62.5, reps: 10, heavier: false),
              "a set fell short: the weight stays")
        check(Progression.next(exercise: 1, last: [set(62.5, 8), set(62.5, 7)], goalReps: 8) == NextSet(kg: 62.5, reps: 8, heavier: false)
              && Progression.next(exercise: 1, last: [set(62.5, 8), set(62.5, 9)], goalReps: 8) == NextSet(kg: 65, reps: 8, heavier: true),
              "a plan's reps are what to reach")
        check(Progression.next(exercise: 11, last: [set(80, 5), set(80, 5)], goalReps: 5) == NextSet(kg: 85, reps: 5, heavier: true)
              && Exercise.step(10) == 5 && Exercise.step(1) == 2.5 && Exercise.step(77) == 2.5, "the big leg and back lifts go up by five")
        check(Progression.next(exercise: 1, last: [set(60, 12), set(62.5, 10), set(65, 8)]) == NextSet(kg: 65, reps: 10, heavier: false),
              "only the sets at the heaviest weight count")
        check(Progression.next(exercise: 4, last: [set(nil, 15), set(nil, 12)]) == NextSet(kg: nil, reps: 16, heavier: false)
              && Progression.next(exercise: 4, last: [set(nil, 15)])?.text == "16 reps", "without a weight it is one rep more")
        check(Progression.next(exercise: 1, last: []) == nil, "nothing done, nothing to say")
        check(Progression.next(exercise: 1, last: [set(500, 10)])?.kg == 500, "no more than the watch can note")
        check(Progression.reason(NextSet(kg: 62.5, reps: 10, heavier: true), last: tens).contains("60 kg")
              && Progression.reason(NextSet(kg: 62.5, reps: 10, heavier: false), last: []).contains("62.5 kg"), "and it says why")
        check(Exercise.muscle(1) == "Chest" && Exercise.muscle(11) == "Legs" && Exercise.muscle(29) == "Other" && Exercise.muscle(77) == nil,
              "every exercise has its group of muscles")
    }

    static func week() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        let hour: Int64 = 3_600_000, day: Int64 = 86_400_000
        // Monday 29 December 2025, midnight
        let monday: Int64 = 1_766_966_400_000
        func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }
        func parts(_ start: Int64, minutes: Double, kind: Workout.Kind, load: Double, calories: Double? = nil, sets: [WorkoutSet] = []) -> [WorkoutPart] {
            let end = start + Int64(minutes * 60_000)
            var list = [WorkoutPart(field: .kind, startMs: start, endMs: end, value: Double(kind.rawValue)),
                        WorkoutPart(field: .seconds, startMs: start, endMs: end, value: minutes * 60),
                        WorkoutPart(field: .load, startMs: start, endMs: end, value: load)]
            if let calories { list.append(WorkoutPart(field: .calories, startMs: start, endMs: end, value: calories)) }
            for (i, set) in sets.enumerated() {
                let at = start + Int64(i)
                list.append(WorkoutPart(field: .set, startMs: at, endMs: end, value: Double(set.reps)))
                if let exercise = set.exercise { list.append(WorkoutPart(field: .exercise, startMs: at, endMs: end, value: Double(exercise))) }
                if let kg = set.kg { list.append(WorkoutPart(field: .weight, startMs: at, endMs: end, value: kg)) }
            }
            return list
        }
        func steps(_ offset: Int64, _ count: Double) -> Reading {
            Reading(kind: .steps, startMs: monday + offset * day + 10 * hour, endMs: monday + offset * day + 10 * hour + 300_000, value: count)
        }
        func bench(_ kg: Double, _ reps: Int) -> WorkoutSet { WorkoutSet(reps: reps, exercise: 1, kg: kg) }
        func squat(_ kg: Double, _ reps: Int) -> WorkoutSet { WorkoutSet(reps: reps, exercise: 11, kg: kg) }

        let store = ReadingStore()
        try store.add(
            [steps(0, 9000), steps(1, 4000), steps(2, 12000), steps(-7, 5000)],
            parts: parts(monday + 7 * hour, minutes: 40, kind: .strength, load: 118, calories: 300,
                         sets: [bench(60, 10), bench(60, 10), bench(60, 10), squat(80, 5), squat(80, 5), WorkoutSet(reps: 15, exercise: 4)])
                + parts(monday + 2 * day + 18 * hour, minutes: 30, kind: .treadmill, load: 90, calories: 250)
                + parts(monday + 4 * day + 7 * hour, minutes: 25, kind: .strength, load: 40,
                        sets: [bench(62.5, 8), bench(62.5, 7), WorkoutSet(reps: 12, exercise: 7, kg: 45)])
                + parts(monday - 6 * day + 7 * hour, minutes: 30, kind: .strength, load: 50, sets: [bench(57.5, 10), squat(85, 3)]),
            totals: [
                DayTotal(kind: .calories, dayMs: monday, atMs: monday + day, value: 2200),
                DayTotal(kind: .calories, dayMs: monday + day, atMs: monday + 2 * day, value: 2000),
                DayTotal(kind: .load, dayMs: monday, atMs: monday + day, value: 60),
            ])
        func night(_ offset: Int64, _ score: Int?, _ resting: Double?, _ asleep: Double?) -> Recovery {
            Recovery(day: date(monday + offset * day), score: score, resting: resting, usual: nil, hoursAsleep: asleep, nightsBefore: 0)
        }
        let nights = [night(-7, 60, 53, 7.25), night(0, 80, 52, 7.5), night(1, 20, 58, 6), night(2, 50, 55, nil)]
        // The Wednesday after the week
        let now = date(monday + 9 * day + 12 * hour)
        let all = store.workouts()
        let week = WeekReport(start: date(monday), store: store, workouts: all, recoveries: nights, now: now, calendar: calendar)
        let before = WeekReport(start: date(monday - 7 * day), store: store, workouts: all, recoveries: nights, now: now, calendar: calendar)

        check(WeekReport.firstDay(of: now, calendar: calendar) == date(monday + 7 * day), "a week starts where the calendar says")
        check(week.isOver && week.wholeDay && week.days.count == 7 && week.finished.count == 7 && week.end == date(monday + 7 * day), "a week that is over has seven finished days")
        check(week.workouts.count == 3 && week.workoutSeconds == 5700 && week.workoutCalories == 550 && before.workouts.count == 1,
              "the week's workouts are the ones that started in it")
        check(week.days[0].effort == DayEffort(day: date(monday), workouts: 118, other: 60) && week.days[1].effort.score == 0
              && abs((week.averageEffort ?? 0) - (Effort.score(load: 178) + Effort.score(load: 90) + Effort.score(load: 40)) / 3) < 1e-9,
              "the effort is the day's, averaged over the days that had any")
        check(week.target == (1, 2, 0, 3), "a day to take easy that was taken easy matches what the recovery suggested, and two days stayed under")
        check(week.averageRecovery == 50 && week.averageResting == 55 && week.averageSleep == 6.75, "recovery, resting heart rate and sleep are averaged over the nights there are")
        check(abs((week.averageSteps ?? 0) - 25_000.0 / 3) < 1e-9 && week.daysReaching(steps: 8000) == 2 && week.averageCalories == 2100,
              "steps and calories are averaged over the days the watch counted any")
        check(week.muscles == [WeekReport.Muscle(name: "Chest", sets: 6, volume: 2737.5), WeekReport.Muscle(name: "Legs", sets: 2, volume: 800),
                               WeekReport.Muscle(name: "Back", sets: 1, volume: 540)]
              && week.untrained == ["Shoulders", "Arms", "Core"] && week.sets == 9 && week.volume == 4077.5,
              "sets and kilograms go to their group of muscles, the one with the most first")
        check(week.bests == [WeekReport.Best(exercise: 1, set: bench(62.5, 8))], "a best set counts when it beats every set before the week")
        check(week.words(before: before, stepsGoal: 8000, sleepGoal: 8) == [
            "3 workouts, 1 hr 35 min in all, 2 more than the week before.",
            "Your effort matched what your recovery suggested on 1 of 3 days: under on 2.",
            "Sleep averaged 6 hr 45 min a night, 30 min less than the week before. Your goal is 8 hr.",
            "Recovery averaged 50%, down from 60%.",
            "Your resting heart rate averaged 55 bpm, 2 beats higher than the week before.",
            "\(8333.formatted()) steps a day on average, with your goal reached on 2 days.",
            "New best: Bench press 62.5 kg × 8.",
            "No sets for shoulders, arms and core.",
        ], "the week in words")

        let pair = WeekReport.pair(back: 1, store: store, now: now, calendar: calendar)
        check(pair.week.start == date(monday) && pair.before.start == date(monday - 7 * day) && pair.week.workouts.count == 3
              && pair.week.muscles == week.muscles, "the last week and the one before it are found from today")
        let running = WeekReport.pair(back: 0, store: store, now: now, calendar: calendar).week
        check(running.start == date(monday + 7 * day) && !running.isOver && running.days.count == 3 && running.finished.count == 2
              && running.words(before: pair.week, stepsGoal: 8000, sleepGoal: 8) == ["No workouts yet."],
              "a week that is still running is told as far as it has come")
        check(WeekReport.list([]) == "" && WeekReport.list(["legs"]) == "legs" && WeekReport.list(["legs", "core"]) == "legs and core"
              && WeekReport.count(1, "set") == "1 set" && duration(5700) == "1 hr 35 min", "lists and counts read naturally")
    }

    /// The same bytes as in HealthLinkTest.kt.
    static func dayTotals() throws {
        var a = FrameAssembler()
        _ = a.add(bytes("100433009467679b010000004668699b0100000000b944"))
        let noon = DayTotal(kind: .calories, dayMs: 1_766_966_400_000, atMs: 1_767_000_000_000, value: 1480)
        check(a.add(bytes("1104010016c74316")) == .batch(id: 4, count: 1, readings: [], parts: [], totals: [noon]), "a day's calories decode")
        let store = ReadingStore()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        try store.add([], totals: [noon])
        var evening = noon
        evening.atMs += 6 * 3_600_000
        evening.value = 2210
        try store.add([], totals: [evening])
        check(store.dayTotal(.calories, on: noon.day, calendar: calendar) == 2210, "the newest total of a day counts")
        try store.add([], totals: [noon])
        check(store.dayTotal(.calories, on: noon.day, calendar: calendar) == 2210, "an older one doesn't take its place")
        check(store.dayTotal(.calories, on: noon.day.addingTimeInterval(86_400), calendar: calendar) == nil, "the next day has none yet")
        let month = DateInterval(start: noon.day.addingTimeInterval(-86_400), duration: 3 * 86_400)
        check(store.dayTotals(.calories, in: month) == [evening], "one total a day")

        // What the heart did outside workouts comes the same way, as the highest type there is
        var b = FrameAssembler()
        _ = b.add(bytes("100534009467679b010000004668699b0100000000ac42"))
        let moved = DayTotal(kind: .load, dayMs: 1_766_966_400_000, atMs: 1_767_000_000_000, value: 86)
        check(b.add(bytes("110501006f0272a1")) == .batch(id: 5, count: 1, readings: [], parts: [], totals: [moved]), "a day's effort outside workouts decodes")
        check(LinkProtocol.highestType == 52 && DayTotal.Kind.load.rawValue == 52, "and the app tells the watch it knows it")
        check(!store.countsWholeDays, "a watch app that never sent one counts workouts only")
        try store.add([], totals: [moved])
        check(store.countsWholeDays && store.dayTotal(.load, on: noon.day, calendar: calendar) == 86
              && store.dayTotal(.calories, on: noon.day, calendar: calendar) == 2210, "it is kept apart from the calories")
        let gym = noon.dayMs + 7 * 3_600_000
        try store.add([], parts: [
            WorkoutPart(field: .kind, startMs: gym, endMs: gym + 3_000_000, value: 1), WorkoutPart(field: .load, startMs: gym, endMs: gym + 3_000_000, value: 118),
        ])
        let whole = DayEffort(day: noon.day, store: store, workouts: store.workouts(), calendar: calendar)
        check(whole == DayEffort(day: noon.day, workouts: 118, other: 86) && abs(whole.score - 12.692) < 0.001 && whole.score == Effort.score(load: 204)
              && abs(whole.workoutShare - 118.0 / 204) < 1e-9 && whole.workoutPart < Effort.score(load: 118),
              "a day's effort is of its workouts and the rest of the day together: the loads add up")
        let before = DayEffort(day: noon.day.addingTimeInterval(-86_400), store: store, workouts: store.workouts(), calendar: calendar)
        check(before.other == nil && before.score == 0 && before.workoutShare == 0 && before.workoutPart == 0, "a day with nothing has no effort")
    }

    /// The same bytes as in the watch app's PlanTest.kt and HealthLinkTest.kt. Change all of them together.
    static func plans() {
        let push = Plan(name: " Push day ", items: [
            Plan.Item(exercise: 1, sets: 4, reps: 10, kg: 60), Plan.Item(exercise: 2, sets: 3, reps: 12, kg: 42.5), Plan.Item(exercise: 4, sets: 3, reps: 15),
        ])
        // Its second line is an exercise neither app has a name for yet
        let legs = Plan(name: "Legs \u{2013} heavy", items: [Plan.Item(exercise: 11, sets: 5, reps: 5, kg: 100), Plan.Item(exercise: 77, sets: 2, reps: 8, kg: 20)])
        let empty = Plan(name: "Nothing yet")
        let sent = "01020850757368206461790301040a580202030ca90104030f00000e4c65677320e28093206865617679020b0505e8034d0208c800"
        let encoded = PlanCode.encode([push, empty, legs])
        check(Data(encoded) == bytes(sent), "plans are written as the watch reads them, and one without lines isn't sent")
        check(PlanCode.crc([push, empty, legs]) == 4_177_582_460 && PlanCode.crc([empty]) == 0 && PlanCode.crc([]) == 0,
              "the watch answers with their checksum, and nothing to send is the same as no plans there")
        let writes = LinkProtocol.plans(encoded, transfer: 5, maxWrite: 40)
        check(writes == [
            "040501020850757368206461790301040a580202030ca90104030f00000e4c65677320e280932068",
            "040565617679020b0505e8034d0208c800",
            "050535007cd900f9",
        ].map(bytes), "plans go in pieces that each fit one write, then the end")
        let roomy = LinkProtocol.plans(encoded, transfer: 6, maxWrite: 512)
        check(roomy.count == 2 && roomy[0].count == 55 && roomy[1] == bytes("050635007cd900f9"), "one piece when the link has the room")
        check(LinkProtocol.plans(PlanCode.encode([]), transfer: 1, maxWrite: 182).map { [UInt8]($0) } == [[4, 1, 1, 0], [5, 1, 2, 0, 0xbe, 0x23, 0xc2, 0x58]],
              "no plans is sent too, so the watch drops the ones it has")

        var a = FrameAssembler()
        check(a.add(bytes("147cd900f9")) == .plans(4_177_582_460) && a.add(bytes("1400000000")) == .plans(0) && a.add(bytes("14ff")) == nil,
              "the watch says which plans it keeps")
        _ = a.add(bytes("100701004668699b010000004668699b0100000000914202004668699b010000e0d96c699b0100000080a043"))
        _ = a.add(bytes("147cd900f9"))
        if case .batch(7, 2, _, _, _)? = a.add(bytes("1107020006601874")) {
            check(true, "a word about plans in the middle of a batch leaves the batch whole")
        } else {
            check(false, "a word about plans in the middle of a batch leaves the batch whole")
        }

        let long = PlanCode.encode([Plan(name: "a" + String(repeating: "\u{e9}", count: 30), items: [Plan.Item(exercise: 1)])])
        check(long[2] == 39 && long.count == 2 + 1 + 39 + 1 + 5 && String(decoding: long[3..<42], as: UTF8.self).hasSuffix("\u{e9}"),
              "a long name is cut between two characters")
        check(PlanCode.encode(Array(repeating: push, count: 15))[1] == 12, "no more plans are sent than the watch keeps")
        check(push.summary == "3 exercises, 10 sets" && empty.summary == "No exercises yet" && Plan().title == "Plan" && push.title == "Push day"
              && push.items.map(\.text) == ["4 \u{d7} 10, 60 kg", "3 \u{d7} 12, 42.5 kg", "3 \u{d7} 15"], "a plan in words")

        let start: Int64 = 1_767_000_000_000
        func workout(_ sets: [WorkoutSet]) -> Workout {
            Workout(kind: .strength, startMs: start, endMs: start + 1, seconds: 1, calories: nil, averageHeartRate: nil, maxHeartRate: nil,
                    load: 0, zones: [0, 0, 0, 0, 0], sets: sets)
        }
        let again = Plan(repeating: workout([
            WorkoutSet(reps: 12, exercise: 1, kg: 55), WorkoutSet(reps: 10, exercise: 1, kg: 60), WorkoutSet(reps: 8, exercise: 1, kg: 60),
            WorkoutSet(reps: 20, exercise: 4), WorkoutSet(reps: 9),
        ]), name: "Monday workout")
        check(again?.items.map(\.exercise) == [1, 4] && again?.items.map(\.text) == ["3 \u{d7} 10, 60 kg", "1 \u{d7} 20"] && again?.title == "Monday workout",
              "a workout becomes a plan: each exercise with its sets, its middle reps and its heaviest weight")
        check(Plan(repeating: workout([WorkoutSet(reps: 9)]), name: "") == nil, "but not one whose sets have no exercise")
        let last = Lift.Session(start: Date(timeIntervalSince1970: 0), sets: [WorkoutSet(reps: 12, exercise: 1, kg: 55), WorkoutSet(reps: 8, exercise: 1, kg: 65)])
        check(Plan.Item(exercise: 1, last: last).text == "2 \u{d7} 8, 65 kg" && Plan.Item(exercise: 4, last: nil).text == "3 \u{d7} 10",
              "a new line starts from the last time, or from three sets of ten")
        check(Exercise.groups.flatMap(\.exercises) == Exercise.allCases, "every exercise is in one group, in the watch's order")
    }

    /// The same numbers as in EffortTest.kt, for a day that counts whole.
    static func effortTarget() {
        func whole(_ recovery: Int) -> EffortTarget { EffortTarget(recovery: recovery, wholeDay: true) }
        func workouts(_ recovery: Int) -> EffortTarget { EffortTarget(recovery: recovery, wholeDay: false) }
        check(whole(67) == EffortTarget(from: 13, to: 16) && whole(66) == EffortTarget(from: 10, to: 13)
              && whole(34) == EffortTarget(from: 10, to: 13) && whole(33) == EffortTarget(from: 0, to: 10),
              "the effort target goes by the recovery")
        check(workouts(67) == EffortTarget(from: 10, to: 14) && workouts(66) == EffortTarget(from: 6, to: 10)
              && workouts(34) == EffortTarget(from: 6, to: 10) && workouts(33) == EffortTarget(from: 0, to: 6),
              "a watch app that counts workouts only is asked for less")
        // What was asked of the workouts alone, with an hour in the lowest zone added for the rest of the day
        check([6.0, 10, 14].map { (Effort.score(load: -220 * log(1 - $0 / Effort.max) + 60)).rounded() } == [10, 13, 16], "the one is the other with an ordinary day added")
        check(whole(90).text == "Aim for effort 13 to 16" && whole(10).text == "Keep effort under 10", "the target in words")
        let hard = whole(90), easy = whole(10)
        check(hard.verdict(3) == "Aim for effort 13 to 16 today." && hard.verdict(13) == "Target reached." && hard.verdict(16) == "That's plenty for today."
              && easy.verdict(2) == "Keep effort under 10 today." && easy.verdict(10) == "That's enough for today.", "how the day stands against it")
    }

    /// What goes to Anthropic for the coach, and how its answers are read. No key and no network here:
    /// the model names are made up, since the app takes them from the list it is given.
    static func coach() throws {
        func json(_ text: String) -> Data { Data(text.utf8) }
        let listed = json("""
            {"data": [
              {"type": "model", "id": "fable-new", "display_name": "Fable New", "line": "fable", "lifecycle": "active", "max_tokens": 128000},
              {"type": "model", "id": "opus-new", "display_name": "Opus New", "line": "opus", "lifecycle": "active", "max_tokens": 128000},
              {"type": "model", "id": "opus-old", "display_name": "Opus Old", "line": "opus", "lifecycle": "deprecated", "max_tokens": 64000},
              {"type": "model", "id": "opus-small", "display_name": "Opus Small", "line": "opus", "max_tokens": 4096},
              {"type": "model", "id": "odd-one", "display_name": "Odd One", "line": null, "lifecycle": "active", "max_tokens": null}
            ], "first_id": "fable-new", "has_more": false, "last_id": "odd-one"}
            """)
        let models = try Coach.models(from: listed, status: 200)
        check(models.map(\.id) == ["fable-new", "opus-new", "opus-small", "odd-one"], "a model on its way out is left out")
        check(models[1].name == "Opus New" && models[1].maxTokens == 128000 && models[3].maxTokens == nil && models[3].line == nil, "a model's name, line and room are read")
        check(Coach.preferred(models, chosen: nil)?.id == "opus-new", "the newest of the opus line is asked")
        check(Coach.preferred(models, chosen: "odd-one")?.id == "odd-one" && Coach.preferred(models, chosen: "gone")?.id == "opus-new",
              "a picked model is kept for as long as the key has it")
        check(Coach.preferred([models[3]], chosen: nil)?.id == "odd-one" && Coach.preferred([], chosen: nil) == nil, "without an opus the first one does")

        let asked = Coach.askRequest(key: "test-key", model: models[1], summary: "SUMMARY", question: "QUESTION")
        let body = try JSONSerialization.jsonObject(with: asked.httpBody ?? Data()) as? [String: Any] ?? [:]
        let sent = (body["messages"] as? [[String: Any]])?.first
        let words = sent?["content"] as? String ?? ""
        check(asked.url?.absoluteString == "https://api.anthropic.com/v1/messages" && asked.httpMethod == "POST"
              && asked.value(forHTTPHeaderField: "Authorization") == "Bearer test-key"
              && asked.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21"
              && asked.value(forHTTPHeaderField: "content-type") == "application/json", "a question goes to Anthropic with the key in its header")
        check(body["model"] as? String == "opus-new" && body["max_tokens"] as? Int == 8000 && (body["system"] as? String)?.isEmpty == false
              && sent?["role"] as? String == "user" && words.contains("QUESTION") && words.contains("SUMMARY"), "the question and the summary go in one message")
        check(Set(body.keys) == ["model", "max_tokens", "system", "messages"], "thinking and effort are left at the model's own")
        let small = Coach.askRequest(key: "k", model: models[2], summary: "", question: "q")
        let unknown = Coach.askRequest(key: "k", model: models[3], summary: "", question: "q")
        func room(_ request: URLRequest) -> Int? {
            ((try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any])?["max_tokens"] as? Int
        }
        check(room(small) == 4096 && room(unknown) == 4096, "a model with less room is asked for less")
        let listing = Coach.modelsRequest(key: "test-key")
        check(listing.url?.absoluteString == "https://api.anthropic.com/v1/models?limit=1000" && listing.httpMethod == "GET" && listing.httpBody == nil
              && listing.value(forHTTPHeaderField: "Authorization") == "Bearer test-key", "trying a key out sends no readings")

        let reply = json("""
            {"id": "msg_1", "type": "message", "role": "assistant", "model": "opus-new",
             "content": [{"type": "thinking", "thinking": "", "signature": "x"}, {"type": "text", "text": "Train legs. "}, {"type": "text", "text": "Sleep early."}],
             "stop_reason": "end_turn", "stop_details": null,
             "usage": {"input_tokens": 900, "cache_creation_input_tokens": null, "cache_read_input_tokens": 100, "output_tokens": 420}}
            """)
        let answer = try Coach.answer(from: reply, status: 200)
        check(answer == Coach.Answer(text: "Train legs. Sleep early.", cutShort: false, inputTokens: 1000, outputTokens: 420), "the answer is the text, without the thinking")
        let cut = try Coach.answer(from: json(#"{"type": "message", "content": [{"type": "text", "text": "Half an ans"}], "stop_reason": "max_tokens", "usage": {"input_tokens": 5, "output_tokens": 7}}"#), status: 200)
        check(cut.cutShort && cut.text == "Half an ans" && cut.outputTokens == 7, "an answer that ran out of room says so")

        func failure(_ data: Data, _ status: Int) -> Coach.Failure? {
            do {
                _ = try Coach.answer(from: data, status: status)
                return nil
            } catch {
                return error as? Coach.Failure
            }
        }
        let nothing = json(#"{"type": "message", "content": [{"type": "thinking", "thinking": ""}], "stop_reason": "max_tokens", "usage": {"input_tokens": 5, "output_tokens": 8000}}"#)
        check(failure(nothing, 200) == .empty, "thinking that used up the room is no answer")
        let refused = json(#"{"type": "message", "content": [], "stop_reason": "refusal", "stop_details": {"type": "refusal", "category": null, "explanation": "Not this."}, "usage": {"input_tokens": 5, "output_tokens": 0}}"#)
        check(failure(refused, 200) == .refused("Not this."), "a refusal is told as one")
        let wrongKey = json(#"{"type": "error", "error": {"type": "authentication_error", "message": "invalid x-api-key"}, "request_id": "req_1"}"#)
        check(failure(wrongKey, 401) == .key("invalid x-api-key") && (try? Coach.models(from: wrongKey, status: 401)) == nil && failure(Data(), 401) == .key(nil),
              "a key that isn't accepted")
        let capped = json(#"{"type": "error", "error": {"type": "rate_limit_error", "message": "You have reached your API usage limits", "details": {"error_code": "enforced_spend_limit_reached"}}}"#)
        check(failure(capped, 429) == .spendLimit && failure(wrongKey, 429) == .busy && failure(Data(), 529) == .busy && failure(json("<html>"), 502) == .busy,
              "a spending limit is told apart from a busy server")
        let poor = json(#"{"type": "error", "error": {"type": "invalid_request_error", "message": "Your credit balance is too low."}}"#)
        check(failure(poor, 400) == .other("Your credit balance is too low.") && failure(json("{}"), 200) == .other("Anthropic answered with something WristLink couldn't read.")
              && failure(wrongKey, 402) == .billing("invalid x-api-key") && failure(wrongKey, 403) == .notAllowed("invalid x-api-key"),
              "other errors come in Anthropic's words")
        check(Coach.Failure.key(nil).message.contains("sk-ant") && Coach.Failure.key("invalid x-api-key").message.hasSuffix("Anthropic said: invalid x-api-key")
              && Coach.Failure.notAllowed("No access to this workspace.").message.hasSuffix("Anthropic said: No access to this workspace.")
              && Coach.Failure.refused(nil).message == "Claude declined to answer that."
              && Coach.Failure.refused("Not this.").message == "Claude declined to answer that: Not this.", "errors in plain words, with Anthropic's own after them")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let today = calendar.date(from: DateComponents(year: 2027, month: 1, day: 10))!
        let now = today.addingTimeInterval(18 * 3600)
        func ms(_ date: Date) -> Int64 { Int64(date.timeIntervalSince1970 * 1000) }
        let gym = ms(today.addingTimeInterval(7 * 3600)), done = gym + 3_000_000
        let store = ReadingStore()
        try store.add(
            [Reading(kind: .steps, startMs: ms(today.addingTimeInterval(9 * 3600)), endMs: ms(today.addingTimeInterval(9.1 * 3600)), value: 4321)],
            parts: [
                WorkoutPart(field: .kind, startMs: gym, endMs: done, value: 1), WorkoutPart(field: .seconds, startMs: gym, endMs: done, value: 2700),
                WorkoutPart(field: .load, startMs: gym, endMs: done, value: 80), WorkoutPart(field: .set, startMs: gym, endMs: done, value: 8),
                WorkoutPart(field: .exercise, startMs: gym, endMs: done, value: 1), WorkoutPart(field: .weight, startMs: gym, endMs: done, value: 65),
            ],
            totals: [DayTotal(kind: .calories, dayMs: ms(today), atMs: ms(now), value: 1850)])
        let summary = Coach.summary(store: store, goals: Coach.Goals(steps: 9000, kilometres: 5, sleepHours: 8), now: now, calendar: calendar)
        check(summary.contains("4321 steps") && summary.contains("1850 kcal") && summary.contains("9000 steps") && summary.contains("no score yet")
              && summary.contains("Effort so far today: 6.4.") && summary.contains("(today, not over)"), "the summary has today and the goals")
        check(summary.contains("strength, 45 min, effort 6.4. Sets: Bench press 65 kg × 8.")
              && summary.contains("Bench press: 65 kg × 8 on ") && summary.contains("one rep estimated at 82 kg, done once."), "and the workouts with their sets and the best ones")
        check(summary.components(separatedBy: "\n").filter { $0.contains(", recovery ") }.count == 7, "seven days are listed")
        // To read in the build's log: this is the kind of text a question goes out with
        print("--- a summary as the coach sends it ---\n\(summary)\n---")
        check(!Coach.summary(store: ReadingStore(), now: now, calendar: calendar).contains("Best sets"), "with no readings it still says what there is")
        check(!summary.contains("from workouts") && !summary.contains("outside them"), "a day that counts workouts only is told plainly")
        // Once the watch counts the rest of the day too, the summary says so and how the day divides
        try store.add([], totals: [DayTotal(kind: .load, dayMs: ms(today), atMs: ms(now), value: 60)])
        let whole = Coach.summary(store: store, goals: Coach.Goals(steps: 9000, kilometres: 5, sleepHours: 8), now: now, calendar: calendar)
        check(whole.contains("Effort so far today: 9.9 (57% from workouts).") && whole.contains("effort 9.9 (57% from workouts)")
              && whole.contains("A day's effort counts its workouts and what the heart did outside them."), "a day that counts whole says so")
        check(Coach.system.contains("unless the summary says it counts the rest of the day too"), "and the coach is told to go by that")
    }

    /// The coach writing plans: what is asked for, in which shape, and how the answer is read. No key
    /// and no network here either.
    static func coachPlans() throws {
        func json(_ text: String) -> Data { Data(text.utf8) }
        let model = Coach.Model(id: "opus-new", name: "Opus New", line: "opus", maxTokens: 128000)
        var wish = Coach.PlanWish()
        check(wish.text == "Write me 3 workout plans, one for each day I train in a week.\nMy aim: build muscle. I train in a gym with barbells, dumbbells and machines. Each workout should fit into about 60 minutes.",
              "what is asked for, in words")
        wish.days = 1
        wish.goal = .strength
        wish.place = .body
        wish.minutes = 45
        wish.note = "  sore left shoulder  "
        check(wish.text == "Write me one workout plan.\nMy aim: get stronger. I train with no equipment, only my body's own weight. Each workout should fit into about 45 minutes.\nAlso: sore left shoulder",
              "and with what to work around")

        let asked = Coach.planRequest(key: "test-key", model: model, summary: "SUMMARY", wish: wish)
        let sent = String(decoding: asked.httpBody ?? Data(), as: UTF8.self)
        let body = try JSONSerialization.jsonObject(with: asked.httpBody ?? Data()) as? [String: Any] ?? [:]
        let words = ((body["messages"] as? [[String: Any]])?.first)?["content"] as? String ?? ""
        check(asked.httpMethod == "POST" && asked.url == Coach.messagesURL && asked.value(forHTTPHeaderField: "Authorization") == "Bearer test-key"
              && Set(body.keys) == ["model", "max_tokens", "system", "messages", "output_config"] && body["max_tokens"] as? Int == 12000
              && body["system"] as? String == Coach.planSystem, "plans are asked for like a question, with the shape of the answer")
        check(words.hasPrefix("Write me one workout plan.") && words.contains("Chest: 1 Bench press, 2 Incline press, 3 Chest fly, 4 Push-up, 5 Dip")
              && words.contains("Core: 27 Crunch, 28 Leg raise") && !words.contains("Other exercise") && words.hasSuffix("My readings from WristLink:\n\nSUMMARY"),
              "with the exercises by number and the summary")
        let format = (body["output_config"] as? [String: Any])?["format"] as? [String: Any]
        let schema = format?["schema"] as? [String: Any]
        let plan = ((schema?["properties"] as? [String: Any])?["plans"] as? [String: Any])?["items"] as? [String: Any]
        let line = ((plan?["properties"] as? [String: Any])?["lines"] as? [String: Any])?["items"] as? [String: Any]
        let exercise = (line?["properties"] as? [String: Any])?["exercise"] as? [String: Any]
        check(format?["type"] as? String == "json_schema" && Set(format?.keys.map { $0 } ?? []) == ["type", "schema"]
              && schema?["required"] as? [String] == ["note", "plans"] && plan?["required"] as? [String] == ["about", "lines", "name"]
              && line?["required"] as? [String] == ["exercise", "kg", "reps", "sets"]
              && [schema, plan, line].allSatisfy { $0?["additionalProperties"] as? Bool == false && $0?["type"] as? String == "object" }
              && exercise?["enum"] as? [Int] == Array(1...28), "every object names all its keys, and an exercise is one of the list")
        // Anthropic writes an answer's keys in the schema's order: a plan and a line must not end on a sentence
        check(sent.contains(#""properties":{"about":"#) && sent.contains(#""properties":{"exercise":"#) && sent.contains(#""properties":{"note":"#)
              && !sent.contains("minimum") && !sent.contains("maximum") && !sent.contains("maxItems"),
              "the keys go out in the alphabet's order, and without the limits the API refuses")

        func reply(_ text: String, reason: String = "end_turn") -> Data {
            let message: [String: Any] = [
                "type": "message", "role": "assistant",
                "content": [["type": "thinking", "thinking": ""], ["type": "text", "text": text]],
                "stop_reason": reason, "usage": ["input_tokens": 1500, "cache_read_input_tokens": 200, "output_tokens": 800],
            ]
            return (try? JSONSerialization.data(withJSONObject: message)) ?? Data()
        }
        let written = """
            {"note": " Two days apart. ", "plans": [
              {"about": "Chest and back.", "lines": [
                 {"exercise": 1, "kg": 61.3, "reps": 8, "sets": 4}, {"exercise": 6, "kg": null, "reps": 500, "sets": 0},
                 {"exercise": 99, "kg": 20, "reps": 10, "sets": 3}, {"exercise": 10, "kg": 900, "reps": 5, "sets": 30},
                 {"exercise": 4, "kg": 0, "reps": 15, "sets": 3}],
               "name": "  Upper body, the long way round and then some  "},
              {"about": "Nothing that is on the list.", "lines": [{"exercise": 29, "kg": 10, "reps": 10, "sets": 3}], "name": "Other"},
              {"about": "", "lines": [{"exercise": 11, "kg": 72.5, "reps": 8, "sets": 4}], "name": " "},
              {"about": "One too many.", "lines": [{"exercise": 12, "kg": 100, "reps": 10, "sets": 3}], "name": "Legs again"}
            ]}
            """
        let answer = try Coach.plans(from: reply(written), status: 200, most: 2)
        func lines(_ day: Coach.PlanAnswer.Day) -> [String] { day.plan.items.map { "\($0.exercise) \($0.text)" } }
        check(answer.days.count == 2 && answer.note == "Two days apart." && answer.inputTokens == 1700 && answer.outputTokens == 800,
              "as many plans as were asked for, with the note")
        check(answer.days[0].plan.name == "Upper body, the long way round" && answer.days[0].about == "Chest and back."
              && lines(answer.days[0]) == ["1 4 \u{d7} 8, 61.5 kg", "6 1 \u{d7} 100", "10 20 \u{d7} 5, 500 kg", "4 3 \u{d7} 15"],
              "a plan is kept within what the watch holds, and a line that isn't on the list is left out")
        check(answer.days[1].plan.name == "Plan 2" && lines(answer.days[1]) == ["11 4 \u{d7} 8, 72.5 kg"],
              "a plan left without lines is dropped, and one without a name gets one")
        check(try Coach.plans(from: reply(written), status: 200).days.map(\.plan.name) == ["Upper body, the long way round", "Plan 2", "Legs again"],
              "without a number asked for, all of them come")
        check(PlanCode.encode(answer.days.map(\.plan)).count > 2, "and the watch can be sent them")

        func failure(_ data: Data, _ status: Int = 200) -> Coach.Failure? {
            do {
                _ = try Coach.plans(from: data, status: status)
                return nil
            } catch {
                return error as? Coach.Failure
            }
        }
        check(failure(reply(written, reason: "max_tokens")) == .unfinished && failure(reply("", reason: "schema_enforcement_failed")) == .mismatch
              && failure(reply(written, reason: "schema_enforcement_failed")) == .mismatch
              && failure(reply("Here are your plans!")) == .mismatch && failure(reply(#"{"note": "", "plans": []}"#)) == .mismatch,
              "plans that were cut short or aren't plans are told apart, and only an answer that ended by itself is read")
        let refused = json(#"{"type": "message", "content": [], "stop_reason": "refusal", "stop_details": {"type": "refusal", "category": null, "explanation": "Not this."}, "usage": {"input_tokens": 5, "output_tokens": 0}}"#)
        let wrongKey = json(#"{"type": "error", "error": {"type": "authentication_error", "message": "invalid x-api-key"}}"#)
        check(failure(refused) == .refused("Not this.") && failure(wrongKey, 401) == .key("invalid x-api-key") && failure(Data(), 529) == .busy,
              "the other failures are the same as for a question")
        check(Coach.Failure.unfinished.message.contains("fewer workouts") && Coach.Failure.mismatch.message == "The answer didn't come out as plans. Ask again.", "in plain words")

        let push = Plan(name: "Push day", items: [Plan.Item(exercise: 1, sets: 4, reps: 10, kg: 60), Plan.Item(exercise: 4, sets: 3, reps: 15)])
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let summary = Coach.summary(store: ReadingStore(), plans: [push, Plan(name: "Empty")], now: Date(timeIntervalSince1970: 1_800_000_000), calendar: calendar)
        check(summary.contains("Workout plans in the app, which the watch leads through set by set:\nPush day: Bench press 4 \u{d7} 10, 60 kg; Push-up 3 \u{d7} 15.")
              && !summary.contains("Empty"), "the coach is told the plans there are")
        check(!Coach.summary(store: ReadingStore(), now: Date(timeIntervalSince1970: 1_800_000_000), calendar: calendar).contains("Workout plans"), "and nothing about plans when there are none")
        // To read in the build's log: this is what goes out when plans are asked for
        print("--- what the coach is sent for plans ---\n\(Coach.planQuestion(wish: wish, summary: "(the summary)"))\n---")
    }

    /// The app's own folder has a space in its name too.
    static func file() throws {
        let place = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: place) }
        let folder = place.appending(path: "Application Support")
        let file = folder.appending(path: "readings.sqlite")
        let reading = Reading(kind: .steps, startMs: 1000, endMs: 2000, value: 3)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try Data().write(to: folder)
        let store = ReadingStore(file: file)
        check((try? store.add([reading])) == nil, "nothing counts as stored while the file can't be opened")
        try FileManager.default.removeItem(at: folder)
        try store.add([reading])
        check(FileManager.default.fileExists(atPath: file.path(percentEncoded: false)), "the same store works once it can")
        check(ReadingStore(file: file).notInAppleHealth(kinds: [.steps], limit: 9).map(\.reading) == [reading], "readings are still there after a restart")
    }

    static func recovery() throws {
        check(Recovery.score(resting: 55, usual: 55, hoursAsleep: 8) == 85, "a usual night")
        check(Recovery.score(resting: 63, usual: 55, hoursAsleep: 5) < 40, "a high heart rate and little sleep")
        check(Recovery.score(resting: 90, usual: 55, hoursAsleep: 1) == 1, "never below 1")
        check(Recovery.score(resting: 40, usual: 55, hoursAsleep: 10) == 100, "never above 100")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let today = calendar.date(from: DateComponents(year: 2027, month: 1, day: 10))!
        let store = ReadingStore()
        func night(_ back: Int, from: Double, to: Double, rate: Double, sleep: Bool = true) throws {
            let day = calendar.date(byAdding: .day, value: -back, to: today)!
            func ms(_ hour: Double) -> Int64 { Int64((day.timeIntervalSince1970 + hour * 3600) * 1000) }
            var readings = stride(from: from, to: to, by: 0.25).map {
                Reading(kind: .heartRate, startMs: ms($0), endMs: ms($0), value: rate)
            }
            // Two halves with a short time awake between them
            let middle = (from + to) / 2
            if sleep {
                readings.append(Reading(kind: .sleep, startMs: ms(from), endMs: ms(middle), value: 1))
                readings.append(Reading(kind: .sleep, startMs: ms(middle + 0.5), endMs: ms(to), value: 1))
            }
            try store.add(readings)
        }
        let noon = today.addingTimeInterval(12 * 3600)
        try night(2, from: -1, to: 7.5, rate: 56)
        try night(1, from: 0, to: 8.5, rate: 58)
        try night(0, from: 1, to: 9.5, rate: 57)
        func latest(_ now: Date) -> Recovery { Recovery.history(days: 1, store: store, now: now, calendar: calendar)[0] }
        check(latest(noon).score == nil && latest(noon).nightsBefore == 2, "no score before three nights are known")
        try night(3, from: 0, to: 8, rate: 57, sleep: false)
        let r = latest(noon)
        check(r.resting == 57 && r.usual == 57 && r.hoursAsleep == 8 && r.score == 85, "a night in two halves is one night")
        let tomorrow = today.addingTimeInterval(24 * 3600)
        try night(-1, from: 0, to: 3, rate: 70, sleep: false)
        check(latest(tomorrow.addingTimeInterval(3 * 3600)).score == nil, "no score in the middle of the night")
        check(latest(tomorrow.addingTimeInterval(9 * 3600)).score == 10, "without sleep, the heart rate alone counts")
        let short = ReadingStore()
        func at(_ hour: Double) -> Int64 { Int64((today.timeIntervalSince1970 + hour * 3600) * 1000) }
        try short.add([Reading(kind: .sleep, startMs: at(3), endMs: at(5), value: 1), Reading(kind: .sleep, startMs: at(14), endMs: at(16), value: 1)])
        check(Recovery.history(days: 1, store: short, now: noon, calendar: calendar)[0].hoursAsleep == 2, "a very short night still counts")
        let nap = ReadingStore()
        try nap.add([Reading(kind: .sleep, startMs: at(14), endMs: at(16), value: 1)])
        check(Recovery.history(days: 1, store: nap, now: noon, calendar: calendar)[0].hoursAsleep == nil, "a nap isn't a night")
    }
}
