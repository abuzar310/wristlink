import Foundation

/// How rested the body looks after a night, from what this watch can tell: the resting heart rate
/// against the user's own usual one, and how long they slept. An estimate of our own. WHOOP also uses
/// heart rate variability, which the watch doesn't give to apps like this one.
struct Recovery: Equatable, Identifiable {
    /// The day the night ended on.
    let day: Date
    /// 1 to 100. Nil while there are too few nights to know what's usual, or no heart rate that night.
    let score: Int?
    let resting: Double?
    let usual: Double?
    let hoursAsleep: Double?
    /// Nights with a heart rate in the two weeks before.
    let nightsBefore: Int

    var id: Date { day }

    static let nightsNeeded = 3
    private static let usualDays = 14

    /// The last `days` days, oldest first.
    static func history(days: Int, store: ReadingStore, now: Date = .now, calendar: Calendar = .current) -> [Recovery] {
        let today = calendar.startOfDay(for: now)
        let nights = (0..<(days + usualDays)).reversed().map { back -> Night in
            Night(endingOn: calendar.date(byAdding: .day, value: -back, to: today)!, store: store, now: now, calendar: calendar)
        }
        return (usualDays..<nights.count).map { i in
            let night = nights[i]
            let before = nights[(i - usualDays)..<i].compactMap(\.resting).sorted()
            let usual = before.count >= nightsNeeded ? before[before.count / 2] : nil
            var score: Int?
            if let resting = night.resting, let usual {
                score = self.score(resting: resting, usual: usual, hoursAsleep: night.hoursAsleep)
            }
            return Recovery(day: night.day, score: score, resting: night.resting, usual: usual,
                            hoursAsleep: night.hoursAsleep, nightsBefore: before.count)
        }
    }

    /// The usual resting heart rate gives 75, and each beat above or below it 5 less or more. Sleep
    /// goes from 0 at three hours to 100 at eight, and counts for two fifths if it was recorded.
    static func score(resting: Double, usual: Double, hoursAsleep: Double?) -> Int {
        let heart = min(max(75 - 5 * (resting - usual), 0), 100)
        guard let hoursAsleep else { return max(1, Int(heart.rounded())) }
        let sleep = min(max((hoursAsleep - 3) / 5 * 100, 0), 100)
        return max(1, Int((heart * 0.6 + sleep * 0.4).rounded()))
    }

    /// The average of the lowest quarter, so waking up for a moment doesn't count. Nil with too few.
    static func resting(_ rates: [Double]) -> Double? {
        guard rates.count >= 5 else { return nil }
        let lowest = rates.sorted().prefix(max(rates.count / 4, 3))
        return lowest.reduce(0, +) / Double(lowest.count)
    }
}

private struct Night {
    let day: Date
    let resting: Double?
    let hoursAsleep: Double?

    init(endingOn day: Date, store: ReadingStore, now: Date, calendar: Calendar) {
        self.day = day
        let end = calendar.date(byAdding: .day, value: 1, to: day)!
        // It may start the evening before
        let sleep = store.readings(.sleep, in: DateInterval(start: day.addingTimeInterval(-12 * 3600), end: end))
            .filter { $0.end < end }
        // Short times awake don't end a night, and naps don't count as one
        var longest: (span: DateInterval, asleep: TimeInterval)?
        var current: (span: DateInterval, asleep: TimeInterval)?
        for s in sleep {
            let length = s.end.timeIntervalSince(s.start)
            if let c = current, s.start.timeIntervalSince(c.span.end) < 90 * 60 {
                current = (DateInterval(start: c.span.start, end: max(c.span.end, s.end)), c.asleep + length)
            } else {
                current = (DateInterval(start: s.start, end: s.end), length)
            }
            if let c = current, c.span.end >= day, c.asleep > longest?.asleep ?? 0 { longest = c }
        }
        let span: DateInterval
        // An hour is enough for sleep that began at night: a very short night should count as one
        let small = calendar.date(byAdding: .hour, value: 5, to: day)!
        if let longest, longest.asleep >= 3 * 3600 || (longest.asleep >= 3600 && longest.span.start < small) {
            span = longest.span
            hoursAsleep = longest.asleep / 3600
        } else {
            // No sleep recorded: the small hours, once they're over
            span = DateInterval(start: day, end: calendar.date(byAdding: .hour, value: 8, to: day)!)
            hoursAsleep = nil
            guard now >= span.end else {
                resting = nil
                return
            }
        }
        resting = Recovery.resting(store.readings(.heartRate, in: span).map(\.value))
    }
}
