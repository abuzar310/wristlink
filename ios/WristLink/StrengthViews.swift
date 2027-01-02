import Charts
import SwiftUI

/// Where the strength screens are.
enum StrengthPage: Hashable {
    case all
    /// The place in the watch's list of exercises.
    case lift(Int)
}

private let strengthColor = Color.purple

/// The exercises done lately: the best set of each, and whether the last time beat it.
struct StrengthCard: View {
    let lifts: [Lift]
    private static let shown = 5

    var body: some View {
        Card {
            CardHeader(title: "Strength", symbol: "dumbbell.fill", color: strengthColor) {
                if lifts.count > Self.shown {
                    NavigationLink(value: StrengthPage.all) { Chevron(text: "All \(lifts.count)") }
                }
            }
            VStack(spacing: 10) {
                ForEach(lifts.prefix(Self.shown)) { lift in
                    NavigationLink(value: StrengthPage.lift(lift.exercise)) { LiftRow(lift: lift) }
                }
            }
        }
    }
}

struct LiftRow: View {
    let lift: Lift

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(lift.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    if lift.isNewBest {
                        Text("New best").font(.caption2.weight(.semibold)).foregroundStyle(.green)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.green.opacity(0.18), in: .capsule)
                    }
                }
                Text("\(lift.last.start.formatted(.dateTime.day().month(.abbreviated))), \(lift.last.sets.count == 1 ? "1 set" : "\(lift.last.sets.count) sets")")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 0) {
                Text(lift.best.set.text).font(.subheadline.weight(.semibold)).fontDesign(.rounded).foregroundStyle(.primary)
                Text("best").font(.caption).foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// Every exercise there are sets of.
struct StrengthView: View {
    private var link = WatchLink.shared

    var body: some View {
        // Read again when readings arrive
        let _ = link.dataVersion
        let lifts = Strength.lifts(ReadingStore.shared.workouts())
        List(lifts) { lift in
            NavigationLink(value: StrengthPage.lift(lift.exercise)) {
                LabeledContent {
                    Text(lift.best.set.text)
                } label: {
                    Text(lift.title)
                    Text("\(lift.sessions.count == 1 ? "Once" : "\(lift.sessions.count) times"), last \(lift.last.start.formatted(.dateTime.day().month(.abbreviated)))")
                }
            }
        }
        .navigationTitle("Strength")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One exercise: the best there has been, how it went each time, and every set.
struct LiftView: View {
    let exercise: Int
    private var link = WatchLink.shared

    init(exercise: Int) { self.exercise = exercise }

    var body: some View {
        // Read again when readings arrive
        let _ = link.dataVersion
        let lift = Strength.lifts(ReadingStore.shared.workouts()).first { $0.exercise == exercise }
        List {
            if let lift {
                let weighted = lift.sessions.contains { $0.best.kg != nil }
                Section {
                    LabeledContent("Best set", value: "\(lift.best.set.text), \(lift.best.day.formatted(.dateTime.day().month(.abbreviated)))")
                    if let most = lift.oneRepMax {
                        LabeledContent("One rep, estimated", value: "\(Strength.kilograms(most.rounded())) kg")
                    }
                    LabeledContent("Done", value: lift.sessions.count == 1 ? "Once" : "\(lift.sessions.count) times")
                }
                // What a plan asks for is what to reach before the weight goes up
                let goal = PlanStore.shared.plans.flatMap(\.items).first { $0.exercise == exercise }?.reps
                if let next = Progression.next(exercise: exercise, last: lift.last.sets, goalReps: goal) {
                    Section {
                        LabeledContent("To try next time", value: next.text)
                    } footer: {
                        Text(Progression.reason(next, last: lift.last.sets))
                    }
                }
                if lift.sessions.count > 1 {
                    Section(weighted ? "Heaviest set each time" : "Most reps each time") {
                        Chart(lift.sessions) { session in
                            let value = weighted ? session.best.kg ?? 0 : Double(session.best.reps)
                            LineMark(x: .value("Day", session.start), y: .value(weighted ? "Kilograms" : "Reps", value))
                                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                                .foregroundStyle(strengthColor)
                            PointMark(x: .value("Day", session.start), y: .value(weighted ? "Kilograms" : "Reps", value))
                                .symbolSize(40)
                                .foregroundStyle(strengthColor)
                        }
                        .chartYScale(domain: .automatic(includesZero: false))
                        // Room at both ends, so the first and the last time aren't on the edge
                        .chartXScale(range: .plotDimension(padding: 16))
                        .chartXAxis {
                            AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                                AxisGridLine()
                                AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                            }
                        }
                        .frame(height: 170)
                        .padding(.vertical, 6)
                    }
                }
                Section("Each time") {
                    ForEach(lift.sessions.reversed()) { session in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(session.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                            Text(session.sets.map(\.text).joined(separator: ", ")).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                if weighted {
                    Section("About") {
                        Text("The one rep estimate is Epley's rule of thumb: the weight times one plus a thirtieth of the reps. A guide, not a test of your limit.")
                            .font(.subheadline)
                    }
                }
            } else {
                Text("No sets of this exercise yet.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle(Exercise.title(exercise))
        .navigationBarTitleDisplayMode(.inline)
    }
}
