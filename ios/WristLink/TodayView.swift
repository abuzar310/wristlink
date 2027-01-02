import Charts
import SwiftUI

/// Today's readings: rings for the goals, then a card for each kind.
struct TodayView: View {
    let openWatch: () -> Void

    private var link = WatchLink.shared
    @State private var editGoals = false
    @AppStorage("goalSteps") private var goalSteps = 8000.0
    @AppStorage("goalDistance") private var goalDistance = 5.0
    @AppStorage("goalSleep") private var goalSleep = 8.0

    private enum Page: Hashable { case recovery, effort, calories, week }
    @State private var path = NavigationPath()

    init(openWatch: @escaping () -> Void) {
        self.openWatch = openWatch
        #if DEBUG
        if Demo.screen == "heart" { _path = State(initialValue: NavigationPath([Metric.heartRate])) }
        if Demo.screen == "sleep" { _path = State(initialValue: NavigationPath([Metric.sleep])) }
        if Demo.screen == "recovery" { _path = State(initialValue: NavigationPath([Page.recovery])) }
        if Demo.screen == "effort" { _path = State(initialValue: NavigationPath([Page.effort])) }
        if Demo.screen == "calories" { _path = State(initialValue: NavigationPath([Page.calories])) }
        if Demo.screen == "week" { _path = State(initialValue: NavigationPath([Page.week])) }
        #endif
    }

    var body: some View {
        NavigationStack(path: $path) {
            // Read again when readings arrive, and whenever this is drawn on a new day
            let _ = link.dataVersion
            let today = Today()
            ScrollView {
                VStack(spacing: 14) {
                    ExpiryNote()
                    if today.isEmpty {
                        empty
                    } else {
                        let recovery = Recovery.history(days: 1, store: .shared).last
                        if let recovery {
                            NavigationLink(value: Page.recovery) { RecoveryCard(recovery: recovery) }
                        }
                        NavigationLink(value: Page.effort) {
                            EffortCard(effort: today.effort, recovery: recovery?.score, wholeDay: today.wholeDay)
                        }
                        goals(today)
                        NavigationLink(value: Metric.heartRate) { HeartCard(today: today) }
                        HStack(spacing: 14) {
                            NavigationLink(value: Metric.sleep) { SmallCard(metric: .sleep, value: today.sleep) }
                            NavigationLink(value: Metric.floors) { SmallCard(metric: .floors, value: today.floors) }
                        }
                        if let calories = today.calories {
                            NavigationLink(value: Page.calories) { CaloriesCard(calories: calories) }
                        }
                        NavigationLink(value: Page.week) { WeekReportCard(workouts: today.workouts) }
                    }
                }
                .buttonStyle(CardButton())
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Today")
            .navigationDestination(for: Metric.self) { MetricView(metric: $0) }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .recovery: RecoveryView()
                case .effort: EffortView()
                case .calories: CaloriesView()
                case .week: WeekView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: openWatch) {
                        Image(systemName: link.status.isLinked ? "dot.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash")
                    }
                    .tint(link.status.isLinked ? .green : .secondary)
                    .accessibilityLabel(link.title)
                }
            }
            .sheet(isPresented: $editGoals) { goalsSheet }
        }
    }

    private func goals(_ today: Today) -> some View {
        let rows = [
            Goal(metric: .steps, value: today.steps, goal: goalSteps),
            Goal(metric: .distance, value: today.distance, goal: goalDistance),
            Goal(metric: .sleep, value: today.sleep, goal: goalSleep),
        ]
        return Card {
            CardHeader(title: "Goals", symbol: "target", color: .orange) {
                Button("Edit") { editGoals = true }.font(.subheadline).buttonStyle(.borderless)
            }
            HStack(spacing: 22) {
                Rings(rings: rows.map { RingValue(id: $0.metric.title, fraction: $0.value / $0.goal, color: $0.metric.color) })
                    .frame(width: 132)
                VStack(alignment: .leading, spacing: 11) {
                    ForEach(rows) { row in
                        NavigationLink(value: row.metric) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(row.metric.title).font(.subheadline.weight(.medium)).foregroundStyle(row.metric.color)
                                HStack(alignment: .firstTextBaseline, spacing: 4) {
                                    MetricText(metric: row.metric, value: row.value, size: .title3)
                                    Text("of \(row.goal.formatted())").font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                        }
                    }
                }
            }
        }
    }

    private var empty: some View {
        Card {
            ContentUnavailableView {
                Label("No Readings Yet", systemImage: "waveform.path.ecg")
            } description: {
                Text("On the watch, open WristLink, tap Health sync and allow the sensors. The first readings can take a while.")
            }
        }
    }

    private var goalsSheet: some View {
        NavigationStack {
            Form {
                Stepper(value: $goalSteps, in: 1000...40000, step: 500) {
                    LabeledContent("Steps", value: Metric.steps.text(goalSteps))
                }
                Stepper(value: $goalDistance, in: 1...50, step: 0.5) {
                    LabeledContent("Distance", value: "\(Metric.distance.text(goalDistance)) km")
                }
                Stepper(value: $goalSleep, in: 4...12, step: 0.5) {
                    LabeledContent("Sleep", value: "\(goalSleep.formatted()) hr")
                }
            }
            .navigationTitle("Goals")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { editGoals = false } } }
        }
        .presentationDetents([.medium])
    }
}

private struct Goal: Identifiable {
    let metric: Metric
    let value, goal: Double
    var id: Metric { metric }
}

/// What the store holds for today, in the units people see.
struct Today {
    let day: DateInterval
    let heart: [Reading]
    let steps, distance, floors, sleep: Double
    /// Every workout there is, newest first.
    let workouts: [Workout]
    /// From today's workouts, and from the rest of the day if the watch app counts that.
    let effort: DayEffort
    let wholeDay: Bool
    /// As the watch counts them, or nil before it has sent any today.
    let calories: Double?

    init() {
        let store = ReadingStore.shared
        let start = Calendar.current.startOfDay(for: .now)
        let day = DateInterval(start: start, end: max(Date.now, start.addingTimeInterval(3600)))
        self.day = day
        func sum(_ metric: Metric) -> Double { store.readings(metric, in: day).reduce(0) { $0 + metric.shown($1) } }
        heart = store.readings(.heartRate, in: day)
        steps = sum(.steps)
        distance = sum(.distance)
        floors = sum(.floors)
        workouts = store.workouts()
        effort = DayEffort(day: start, store: store, workouts: workouts)
        wholeDay = store.countsWholeDays
        calories = store.dayTotal(.calories, on: start)
        // Last night's: it may start the evening before
        sleep = store.readings(.sleep, in: DateInterval(start: start.addingTimeInterval(-12 * 3600), end: day.end))
            .filter { $0.end >= start }.reduce(0) { $0 + Metric.sleep.shown($1) }
    }

    var isEmpty: Bool { heart.isEmpty && steps + distance + floors + sleep == 0 }
}

// MARK: Cards

struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 26, style: .continuous))
    }
}

struct CardHeader<Trailing: View>: View {
    let title: String
    let symbol: String
    let color: Color
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack {
            Label(title, systemImage: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(color)
            Spacer()
            trailing
        }
    }
}

struct Chevron: View {
    var text: String?

    var body: some View {
        HStack(spacing: 5) {
            if let text { Text(text).font(.footnote) }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
        }
        .foregroundStyle(.tertiary)
    }
}

private struct HeartCard: View {
    let today: Today

    var body: some View {
        Card {
            CardHeader(title: Metric.heartRate.title, symbol: Metric.heartRate.symbol, color: Metric.heartRate.color) {
                Chevron(text: today.heart.last?.start.formatted(date: .omitted, time: .shortened))
            }
            MetricText(metric: .heartRate, value: today.heart.last?.value)
            if today.heart.count > 1 {
                Chart(today.heart, id: \.startMs) { r in
                    PointMark(x: .value("Time", r.start), y: .value("Heart rate", r.value))
                        .symbolSize(11)
                        .foregroundStyle(Metric.heartRate.color)
                }
                .chartXScale(domain: today.day.start...today.day.end)
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXAxis { AxisMarks(values: .stride(by: .hour, count: 6)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.hour()) } }
                .frame(height: 110)
                .accessibilityLabel("Heart rate today")
            }
        }
    }
}

private struct SmallCard: View {
    let metric: Metric
    let value: Double

    var body: some View {
        Card {
            CardHeader(title: metric.title, symbol: metric.symbol, color: metric.color) { Chevron() }
            MetricText(metric: metric, value: metric == .sleep && value == 0 ? nil : value)
        }
    }
}

/// Cards give a little under the finger.
struct CardButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
    }
}

/// With a free Apple ID the app stops opening after seven days; says so from three days before.
struct ExpiryNote: View {
    var body: some View {
        if let expires = Signature.expires, expires.timeIntervalSinceNow < 3 * 24 * 3600 {
            Card {
                Label("Refresh WristLink soon", systemImage: "clock.badge.exclamationmark.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                Text("It stops opening \(expires.formatted(.relative(presentation: .named))). Refresh or install it again before then. Notifications, calls and music on the watch keep working without it.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}
