import Charts
import SwiftUI

/// What a day's effort is made of, in the order and colours every chart of it uses.
enum EffortPart: String, CaseIterable, Plottable {
    case workouts = "Workouts"
    case rest = "Rest of the day"

    var color: Color { self == .workouts ? .orange : .blue }

    static var scale: KeyValuePairs<EffortPart, Color> { [.workouts: EffortPart.workouts.color, .rest: EffortPart.rest.color] }
}

/// Today's effort against what the recovery suggests.
struct EffortCard: View {
    let effort: DayEffort
    /// Today's recovery in percent, if there is a score.
    let recovery: Int?
    /// The watch app counts what the heart does outside workouts too.
    let wholeDay: Bool

    var body: some View {
        let target = recovery.map { EffortTarget(recovery: $0, wholeDay: wholeDay) }
        Card {
            CardHeader(title: "Effort", symbol: "flame.fill", color: .orange) {
                Chevron(text: target.map { $0.from <= 0 ? "Target under \(Int($0.to))" : "Target \(Int($0.from)) to \(Int($0.to))" })
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(effort.score, format: .number.precision(.fractionLength(1)))
                    .font(.title.weight(.semibold)).fontDesign(.rounded).monospacedDigit()
                Text("of 21").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            }
            EffortBar(effort: effort, target: target)
            if effort.other != nil, effort.load > 0 {
                EffortLegend(share: effort.workoutShare)
            }
            Text(target?.verdict(effort.score) ?? about).font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var about: String {
        (wholeDay ? "From today's workouts and what your heart did outside them." : "From today's workouts on the watch.")
            + " What to aim for shows here once there's a recovery score."
    }
}

/// The scale from 0 to 21, with the stretch to aim for marked on it. The workouts' part comes first.
private struct EffortBar: View {
    let effort: DayEffort
    let target: EffortTarget?

    var body: some View {
        GeometryReader { space in
            let width = space.size.width
            let done = effort.score > 0 ? Swift.max(width * min(effort.score, Effort.max) / Effort.max, 10) : 0
            let split = effort.other == nil ? done : done * effort.workoutShare
            ZStack(alignment: .leading) {
                Capsule().fill(Color(.tertiarySystemFill))
                if let target {
                    Rectangle().fill(Color.green.opacity(0.32))
                        .frame(width: width * (target.to - target.from) / Effort.max)
                        .offset(x: width * target.from / Effort.max)
                }
                if done > 0 {
                    // The two parts end to end, with a sliver of the track between them
                    HStack(spacing: split > 0 && split < done ? 2 : 0) {
                        if split > 0 { EffortPart.workouts.color.frame(width: Swift.max(split - 1, 1)) }
                        if split < done { EffortPart.rest.color.frame(width: Swift.max(done - split - 1, 1)) }
                    }
                    .clipShape(.capsule)
                }
            }
            .clipShape(.capsule)
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }
}

/// Which colour is which, and how the day divides.
private struct EffortLegend: View {
    let share: Double

    var body: some View {
        let workouts = Int((share * 100).rounded())
        HStack(spacing: 14) {
            item(.workouts, workouts)
            item(.rest, 100 - workouts)
        }
        .font(.footnote)
    }

    private func item(_ part: EffortPart, _ percent: Int) -> some View {
        HStack(spacing: 5) {
            Circle().fill(part.color).frame(width: 8, height: 8)
            Text(part.rawValue).foregroundStyle(.secondary)
            Text("\(percent)%").fontWeight(.medium).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Days of effort as bars, the workouts' part below the rest of the day's. `ticks` are the days to
/// put a date under. Without any, every day gets its weekday and the number above its bar, which is
/// for a week.
struct EffortBars: View {
    let days: [DayEffort]
    let domain: ClosedRange<Date>
    var ticks: [Date] = []
    var legend = true

    var body: some View {
        let numbered = ticks.isEmpty
        Chart(days) { day in
            let two = day.score > day.workoutPart + 0.15
            if day.workoutPart > 0 {
                BarMark(x: .value("Day", day.day, unit: .day), yStart: .value("From", 0.0), yEnd: .value("To", day.workoutPart), width: .ratio(0.65))
                    .foregroundStyle(by: .value("Part", EffortPart.workouts))
                    .cornerRadius(2)
                    .annotation(position: .top, spacing: 3) {
                        if numbered && !two { number(day.score) }
                    }
            }
            if two {
                // A little air between the two, where there are two
                BarMark(x: .value("Day", day.day, unit: .day),
                        yStart: .value("From", day.workoutPart > 0 ? day.workoutPart + 0.12 : 0.0), yEnd: .value("To", day.score), width: .ratio(0.65))
                    .foregroundStyle(by: .value("Part", EffortPart.rest))
                    .cornerRadius(2)
                    .annotation(position: .top, spacing: 3) {
                        if numbered { number(day.score) }
                    }
            }
        }
        .chartForegroundStyleScale(EffortPart.scale)
        .chartLegend(legend ? .visible : .hidden)
        .chartXScale(domain: domain)
        .chartYScale(domain: 0...Effort.max)
        .chartYAxis { AxisMarks(values: [0, 7, 14, 21]) }
        .chartXAxis {
            if numbered {
                AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true) }
            } else {
                AxisMarks(values: ticks) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.day().month(.abbreviated)) }
            }
        }
    }

    private func number(_ score: Double) -> some View {
        Text(score, format: .number.precision(.fractionLength(1))).font(.caption2).foregroundStyle(.secondary)
    }
}

/// The effort of the last thirty days, and what it is made of.
struct EffortView: View {
    private var link = WatchLink.shared

    var body: some View {
        // Read again when readings arrive
        let _ = link.dataVersion
        let calendar = Calendar.current
        let store = ReadingStore.shared
        let today = calendar.startOfDay(for: .now)
        let from = calendar.date(byAdding: .day, value: -29, to: today)!
        let end = calendar.date(byAdding: .day, value: 1, to: today)!
        let workouts = store.workouts()
        let days = (0..<30).map { DayEffort(day: calendar.date(byAdding: .day, value: $0, to: from)!, store: store, workouts: workouts, calendar: calendar) }
        // A day that's still running would pull the average down
        let finished = days.dropLast().filter { $0.load > 0 }
        let wholeDay = store.countsWholeDays
        List {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Daily average").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            if finished.isEmpty {
                                Text("–").font(.title.weight(.semibold)).foregroundStyle(.tertiary)
                            } else {
                                Text(finished.reduce(0) { $0 + $1.score } / Double(finished.count), format: .number.precision(.fractionLength(1)))
                                    .font(.title.weight(.semibold)).fontDesign(.rounded)
                                Text("of 21").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                            }
                        }
                        Text("Finished days with any, of the last 30").font(.footnote).foregroundStyle(.secondary)
                    }
                    EffortBars(days: days, domain: from...end, ticks: monthTicks(until: today), legend: wholeDay)
                    .frame(height: 240)
                    .overlay {
                        if days.allSatisfy({ $0.load == 0 }) { Text("No effort yet").foregroundStyle(.secondary) }
                    }
                    .accessibilityLabel("Effort of the last 30 days")
                }
                .padding(.vertical, 6)
            }
            Section("About") {
                Text("Effort says how hard your heart worked in a day, from 0 to 21. A minute counts more the higher your heart rate is, and the scale gets harder to climb the further up you are.")
                if wholeDay {
                    Text("It counts your workouts and the rest of the day. Outside workouts a raised heart rate counts whatever raised it: a brisk walk, stairs, or a tense hour.")
                } else {
                    Text("It counts your workouts. A newer WristLink on the watch counts the rest of the day too.")
                }
                Text("It is WristLink's own estimate from your heart rate and your age, which you set on the watch under Workout, Age and goals. It isn't WHOOP's strain, and the numbers won't match.")
            }
            .font(.subheadline)
        }
        .navigationTitle("Effort")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The calories the watch has counted so far today.
struct CaloriesCard: View {
    let calories: Double

    var body: some View {
        Card {
            CardHeader(title: "Calories", symbol: "bolt.fill", color: .red) { Chevron() }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(calories, format: .number.precision(.fractionLength(0)))
                    .font(.title.weight(.semibold)).fontDesign(.rounded).monospacedDigit()
                Text("kcal").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            }
            Text("Burned so far today, with what your body burns at rest.").font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The calories of the last thirty days.
struct CaloriesView: View {
    private var link = WatchLink.shared

    var body: some View {
        // Read again when readings arrive
        let _ = link.dataVersion
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let from = calendar.date(byAdding: .day, value: -29, to: today)!
        let end = calendar.date(byAdding: .day, value: 1, to: today)!
        let days = ReadingStore.shared.dayTotals(.calories, in: DateInterval(start: from.addingTimeInterval(-3 * 3600), end: end))
        // A day that's still running would pull the average down
        let finished = days.filter { $0.day < today.addingTimeInterval(-3 * 3600) }
        List {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Daily average").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            if finished.isEmpty {
                                Text("–").font(.title.weight(.semibold)).foregroundStyle(.tertiary)
                            } else {
                                Text(finished.reduce(0) { $0 + $1.value } / Double(finished.count), format: .number.precision(.fractionLength(0)))
                                    .font(.title.weight(.semibold)).fontDesign(.rounded)
                                Text("kcal").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                            }
                        }
                        Text("Finished days of the last 30").font(.footnote).foregroundStyle(.secondary)
                    }
                    Chart(days, id: \.dayMs) { day in
                        BarMark(x: .value("Day", day.day, unit: .day), y: .value("Calories", day.value), width: .ratio(0.65))
                            .foregroundStyle(Color.red.gradient)
                            .cornerRadius(3)
                    }
                    .chartXScale(domain: from...end)
                    .chartXAxis {
                        AxisMarks(values: monthTicks(until: today)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.day().month(.abbreviated)) }
                    }
                    .frame(height: 240)
                    .overlay {
                        if days.isEmpty { Text("No readings").foregroundStyle(.secondary) }
                    }
                }
                .padding(.vertical, 6)
            }
            Section("About") {
                Text("All the calories the watch counts for a day: what you burn moving and what your body burns at rest. It counts from midnight, and today's number grows until then.")
                Text("They stay in WristLink. Apple Health keeps active and resting calories apart, and the watch gives only the sum.")
            }
            .font(.subheadline)
        }
        .navigationTitle("Calories")
        .navigationBarTitleDisplayMode(.inline)
    }
}
