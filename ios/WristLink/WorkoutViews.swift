import Charts
import SwiftUI

extension Workout.Kind {
    var title: String {
        switch self {
        case .strength: "Strength"
        case .treadmill: "Treadmill"
        case .walk: "Walk"
        case .bike: "Indoor bike"
        case .hiit: "HIIT"
        case .other: "Workout"
        }
    }

    var symbol: String {
        switch self {
        case .strength: "figure.strengthtraining.traditional"
        case .treadmill: "figure.run"
        case .walk: "figure.walk"
        case .bike: "figure.indoor.cycle"
        case .hiit: "figure.highintensity.intervaltraining"
        case .other: "figure.mixed.cardio"
        }
    }
}

private let workoutColor = Color.orange

/// The workouts recorded on the watch: the last week against the one before, then all of them.
struct WorkoutsView: View {
    private var link = WatchLink.shared
    private var health = AppleHealth.shared
    @State private var path = NavigationPath()
    @State private var askingCoach = false
    @Environment(\.scenePhase) private var scenePhase
    /// This tab is the one in front.
    @State private var shown = false

    init() {
        #if DEBUG
        if Demo.screen == "workout", let first = ReadingStore.shared.workouts().first { _path = State(initialValue: NavigationPath([first])) }
        if Demo.screen == "strength" { _path = State(initialValue: NavigationPath([StrengthPage.lift(Exercise.benchPress.rawValue)])) }
        if Demo.screen == "workouts-week" { _path = State(initialValue: NavigationPath([WeekPage.report])) }
        if Demo.screen == "workouts-live" { _path = State(initialValue: NavigationPath([LivePage.workout])) }
        if Demo.screen?.hasPrefix("plan-") == true, let first = PlanStore.shared.plans.first {
            _path = State(initialValue: NavigationPath([PlanPage.plan(first.id)]))
        }
        #endif
    }

    var body: some View {
        NavigationStack(path: $path) {
            // Read again when readings arrive
            let _ = link.dataVersion
            let workouts = ReadingStore.shared.workouts()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    LiveSlot()
                    if workouts.isEmpty {
                        Card {
                            ContentUnavailableView {
                                Label("No Workouts Yet", systemImage: "figure.strengthtraining.traditional")
                            } description: {
                                Text("On the watch, open Workout and pick one. It shows here when the watch and this iPhone are together.")
                            }
                        }
                        PlansCard(add: newPlan) { askingCoach = true }
                    } else {
                        if health.state == .on && health.workouts == .notAsked { HealthOffer() }
                        WeekCard(workouts: workouts)
                        PlansCard(add: newPlan) { askingCoach = true }
                        let lifts = Strength.lifts(workouts)
                        if !lifts.isEmpty { StrengthCard(lifts: lifts) }
                        Text("History").font(.title3.bold()).padding(.top, 8).padding(.leading, 4)
                        ForEach(workouts) { w in NavigationLink(value: w) { WorkoutRow(workout: w) } }
                    }
                }
                .buttonStyle(CardButton())
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Workouts")
            .navigationDestination(for: Workout.self) { workout in
                WorkoutView(workout: workout) { path.append(PlanPage.plan($0)) }
            }
            .navigationDestination(for: StrengthPage.self) { page in
                switch page {
                case .all: StrengthView()
                case .lift(let exercise): LiftView(exercise: exercise)
                }
            }
            .navigationDestination(for: PlanPage.self) { page in
                switch page {
                case .plan(let id): PlanView(id: id)
                }
            }
            .navigationDestination(for: WeekPage.self) { _ in WeekView() }
            .navigationDestination(for: LivePage.self) { _ in LiveView() }
            .sheet(isPresented: $askingCoach) { CoachPlanSheet() }
        }
        // The watch is asked for the workout as it goes only while this tab is in front of the user
        .onAppear {
            shown = true
            link.showLive(scenePhase == .active)
        }
        .onDisappear {
            shown = false
            link.showLive(false)
        }
        .onChange(of: scenePhase) { _, now in link.showLive(shown && now == .active) }
    }

    private func newPlan() {
        let plan = Plan()
        PlanStore.shared.save(plan)
        path.append(PlanPage.plan(plan.id))
    }
}

/// The card of the workout that runs on the watch, if one does. It reads that by itself: the watch says
/// something about once a second then, which redraws this card and not the whole tab with all it looks up.
private struct LiveSlot: View {
    private var link = WatchLink.shared

    var body: some View {
        if let live = link.live {
            NavigationLink(value: LivePage.workout) { LiveCard(workout: live, said: link.liveAt) }
        }
    }
}

/// Apple Health was turned on before this app could copy workouts there, so it hasn't asked for them.
private struct HealthOffer: View {
    var body: some View {
        Card {
            CardHeader(title: "Apple Health", symbol: "heart.fill", color: .pink) { EmptyView() }
            Text("Your workouts can go to Apple Health too, next to the readings.")
                .font(.subheadline).fixedSize(horizontal: false, vertical: true)
            Button("Allow Workouts") { Task { await AppleHealth.shared.allowWorkouts() } }
                .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(.pink)
        }
    }
}

/// The last seven days, and the seven before to compare with. The week report has more.
private struct WeekCard: View {
    let workouts: [Workout]

    var body: some View {
        let calendar = Calendar.current
        let store = ReadingStore.shared
        let today = calendar.startOfDay(for: .now)
        let days = (0..<7).reversed().map { calendar.date(byAdding: .day, value: -$0, to: today)! }
        let before = calendar.date(byAdding: .day, value: -7, to: days[0])!
        let week = workouts.filter { $0.start >= days[0] }
        let last = workouts.filter { $0.start >= before && $0.start < days[0] }
        // The same effort as everywhere else: the day's, with the workouts' part of it
        let bars = days.map { DayEffort(day: $0, store: store, workouts: workouts, calendar: calendar) }
        let wholeDay = store.countsWholeDays
        Card {
            CardHeader(title: "Last 7 days", symbol: "chart.bar.fill", color: workoutColor) {
                NavigationLink(value: WeekPage.report) { Chevron(text: "Week report") }
            }
            HStack(alignment: .top) {
                tile("Workouts", "\(week.count)", "\(last.count)")
                tile("Time", duration(sum(week, \.seconds)), duration(sum(last, \.seconds)))
                tile("Calories", kcal(week), kcal(last))
            }
            Text(wholeDay ? "Effort of each day, 0 to 21" : "Effort of each day's workouts, 0 to 21").font(.footnote).foregroundStyle(.secondary)
            EffortBars(days: bars, domain: days[0]...today.addingTimeInterval(24 * 3600), legend: wholeDay)
                .frame(height: wholeDay ? 176 : 150)
        }
    }

    private func sum(_ list: [Workout], _ value: (Workout) -> Double) -> Double { list.reduce(0) { $0 + value($1) } }

    private func kcal(_ list: [Workout]) -> String { Int(sum(list) { $0.calories ?? 0 }).formatted() }

    private func tile(_ title: String, _ value: String, _ before: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.footnote).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).fontDesign(.rounded).lineLimit(1).minimumScaleFactor(0.7)
            Text("\(before) before").font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct WorkoutRow: View {
    let workout: Workout

    var body: some View {
        Card {
            HStack(spacing: 14) {
                Image(systemName: workout.kind.symbol)
                    .font(.title3).foregroundStyle(workoutColor)
                    .frame(width: 44, height: 44)
                    .background(workoutColor.opacity(0.15), in: .circle)
                VStack(alignment: .leading, spacing: 2) {
                    Text(workout.kind.title).font(.headline)
                    Text(workout.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
                        .font(.footnote).foregroundStyle(.secondary)
                    Text(facts).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(workout.effort, format: .number.precision(.fractionLength(1))).font(.title3.weight(.semibold)).fontDesign(.rounded)
                    Text("effort").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var facts: String {
        var parts = [duration(workout.seconds)]
        if let calories = workout.calories { parts.append("\(Int(calories)) kcal") }
        if !workout.sets.isEmpty { parts.append(workout.sets.count == 1 ? "1 set" : "\(workout.sets.count) sets") }
        return parts.joined(separator: ", ")
    }
}

/// Everything about one workout.
struct WorkoutView: View {
    let workout: Workout
    /// Shows a plan that was just made from this workout.
    let openPlan: (Plan.ID) -> Void

    var body: some View {
        let heart = ReadingStore.shared.readings(.heartRate, in: DateInterval(start: workout.start, end: workout.end))
        List {
            Section {
                LabeledContent("Time", value: duration(workout.seconds))
                LabeledContent("Effort", value: "\(workout.effort.formatted(.number.precision(.fractionLength(1)))) of 21")
                if let calories = workout.calories { LabeledContent("Calories", value: "\(Int(calories)) kcal") }
                if let rate = workout.averageHeartRate { LabeledContent("Average heart rate", value: "\(Int(rate)) bpm") }
                if let rate = workout.maxHeartRate { LabeledContent("Highest heart rate", value: "\(Int(rate)) bpm") }
            } header: {
                Text("\(workout.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())) to \(workout.end.formatted(date: .omitted, time: .shortened))")
                    .textCase(nil)
            }
            if heart.count > 3 {
                Section("Heart rate") {
                    Chart(heart, id: \.startMs) { r in
                        LineMark(x: .value("Time", r.start), y: .value("Heart rate", r.value))
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                            .foregroundStyle(Metric.heartRate.color)
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .frame(height: 140)
                    .padding(.vertical, 6)
                }
            }
            if workout.zones.contains(where: { $0 > 0 }) {
                Section("Heart rate zones") {
                    ForEach(Array(workout.zones.enumerated()).reversed(), id: \.offset) { i, seconds in zone(i, seconds) }
                }
            }
            ForEach(Array(workout.setsByExercise.enumerated()), id: \.offset) { _, group in
                Section(group.exercise.map { Exercise.title($0) } ?? "Sets") {
                    ForEach(Array(group.sets.enumerated()), id: \.offset) { i, set in
                        LabeledContent("Set \(i + 1)", value: set.text)
                    }
                }
            }
            if Plan(repeating: workout, name: "") != nil {
                let room = PlanStore.shared.hasRoom
                Section {
                    Button("Make a Plan From This Workout", action: makePlan).disabled(!room)
                } footer: {
                    Text(room ? "Its exercises, with their sets and weights, become a plan the watch can lead you through next time."
                         : "The watch keeps twelve plans, and there are twelve. Delete one to make another.")
                }
            }
        }
        .navigationTitle(workout.kind.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func makePlan() {
        let name = "\(workout.start.formatted(.dateTime.weekday(.wide))) workout"
        guard let plan = Plan(repeating: workout, name: name) else { return }
        PlanStore.shared.save(plan)
        openPlan(plan.id)
    }

    private func zone(_ index: Int, _ seconds: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent("\(index + 1)  \(Effort.zoneNames[index])", value: duration(seconds))
            GeometryReader { space in
                Capsule().fill(Color(.tertiarySystemFill))
                    .overlay(alignment: .leading) {
                        Capsule().fill(Metric.heartRate.color.gradient)
                            .frame(width: space.size.width * seconds / max(workout.zones.max() ?? 1, 1))
                    }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
        }
        .padding(.vertical, 2)
    }
}
