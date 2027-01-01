import Charts
import SwiftUI

/// Today's effort from the workouts, against what the recovery suggests.
struct EffortCard: View {
    let effort: Double
    /// Today's recovery in percent, if there is a score.
    let recovery: Int?

    var body: some View {
        let target = recovery.map(EffortTarget.init(recovery:))
        Card {
            CardHeader(title: "Effort", symbol: "flame.fill", color: .orange) {
                if let target {
                    Text(target.from <= 0 ? "Target under \(Int(target.to))" : "Target \(Int(target.from)) to \(Int(target.to))")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(effort, format: .number.precision(.fractionLength(1)))
                    .font(.title.weight(.semibold)).fontDesign(.rounded).monospacedDigit()
                Text("of 21").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            }
            EffortBar(effort: effort, target: target)
            Text(target?.verdict(effort) ?? "From today's workouts on the watch. What to aim for shows here once there's a recovery score.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The scale from 0 to 21, with the stretch to aim for marked on it.
private struct EffortBar: View {
    let effort: Double
    let target: EffortTarget?

    var body: some View {
        GeometryReader { space in
            let width = space.size.width
            let done = width * min(effort, Effort.max) / Effort.max
            ZStack(alignment: .leading) {
                Capsule().fill(Color(.tertiarySystemFill))
                if let target {
                    Rectangle().fill(Color.green.opacity(0.32))
                        .frame(width: width * (target.to - target.from) / Effort.max)
                        .offset(x: width * target.from / Effort.max)
                }
                if effort > 0 {
                    Capsule().fill(Color.orange.gradient).frame(width: Swift.max(done, 10))
                }
            }
            .clipShape(.capsule)
        }
        .frame(height: 10)
        .accessibilityHidden(true)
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
                        AxisMarks(values: .stride(by: .day, count: 7)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.day().month(.abbreviated)) }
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
