import SwiftUI
import UserNotifications

/// Where the week report is, for the tabs that lead to it.
enum WeekPage: Hashable { case report }

/// The way into the week report from Today.
struct WeekReportCard: View {
    let workouts: [Workout]

    var body: some View {
        let start = WeekReport.firstDay(of: .now)
        let week = workouts.filter { $0.start >= start }
        let seconds = week.reduce(0.0) { $0 + $1.seconds }
        let headline = week.isEmpty ? "No workouts yet this week" : "\(WeekReport.count(week.count, "workout")) this week, \(duration(seconds))"
        Card {
            CardHeader(title: "Week", symbol: "calendar", color: .teal) { Chevron(text: "Report") }
            Text(headline).font(.headline)
            Text("How the week compares with the one before: effort, recovery, sleep, steps and strength.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
    }
}

/// A week in words and numbers, against the week before. Worked out on this iPhone.
struct WeekView: View {
    private var link = WatchLink.shared
    /// 0 for the week that is running, 1 for the one that ended last.
    @State private var back: Int
    @State private var reminder = false
    @State private var refused = false
    @AppStorage("goalSteps") private var goalSteps = 8000.0
    @AppStorage("goalSleep") private var goalSleep = 8.0

    init() {
        // On a week's first day there is little of it to read yet: the week that just ended is the news
        let today = Calendar.current.startOfDay(for: .now)
        let usual = WeekReport.firstDay(of: .now) == today ? 1 : 0
        #if DEBUG
        // For pictures: -week 0 or -week 1
        let asked = UserDefaults.standard.string(forKey: "week").map { $0 == "0" ? 0 : 1 }
        _back = State(initialValue: asked ?? usual)
        #else
        _back = State(initialValue: usual)
        #endif
    }

    var body: some View {
        // Read again when readings arrive
        let _ = link.dataVersion
        let pair = WeekReport.pair(back: back, store: .shared)
        let week = pair.week
        let before = pair.before
        ScrollViewReader { proxy in
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("Week", selection: $back) {
                        Text("This week").tag(0)
                        Text("Last week").tag(1)
                    }
                    .pickerStyle(.segmented)
                    Text(Self.range(week)).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(week.words(before: before, stepsGoal: goalSteps, sleepGoal: goalSleep), id: \.self) { line in
                        Text(line).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 6)
            }
            WeekWorkouts(week: week, before: before)
            WeekEffort(week: week)
            WeekAverages(week: week, before: before)
            if week.sets > 0 { WeekStrength(week: week) }
            Section {
                Toggle("Tell Me When a Week Is Over", isOn: Binding(get: { reminder }, set: { setReminder($0) }))
            } footer: {
                Text(refused ? "Notifications for WristLink are off. Allow them in Settings, then turn this on again."
                     : "A notification on \(WeekReminder.dayName) morning, when the week before is complete. This iPhone makes it by itself: nothing is sent anywhere.")
            }
            Section("About") {
                Text("A week runs from \(WeekReminder.dayName), as this iPhone's calendar has it. Everything here is worked out on this iPhone from the watch's readings.")
                Text("Effort and recovery are WristLink's own estimates. A guide, not medical advice.")
            }
            .font(.subheadline)
        }
        .onAppear { showPart(proxy) }
        }
        .navigationTitle("Week")
        .navigationBarTitleDisplayMode(.inline)
        .task { reminder = await WeekReminder.isOn() }
    }

    /// For pictures of what is further down: -part effort, or -part averages.
    private func showPart(_ proxy: ScrollViewProxy) {
        #if DEBUG
        guard let part = UserDefaults.standard.string(forKey: "part") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { proxy.scrollTo(part, anchor: .top) }
        #endif
    }

    /// "29 Dec to 4 Jan"
    private static func range(_ week: WeekReport) -> String {
        let last = week.end.addingTimeInterval(-1)
        return "\(week.start.formatted(.dateTime.day().month(.abbreviated))) to \(last.formatted(.dateTime.day().month(.abbreviated)))"
    }

    private func setReminder(_ on: Bool) {
        reminder = on
        guard on else {
            refused = false
            WeekReminder.turnOff()
            return
        }
        Task { @MainActor in
            let done = await WeekReminder.turnOn()
            reminder = done
            refused = !done
        }
    }
}

/// A number with its name above and the week before's below.
private struct WeekTile: View {
    let title: String
    let value: String
    let before: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.footnote).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).fontDesign(.rounded).lineLimit(1).minimumScaleFactor(0.7)
            Text("\(before) before").font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct WeekWorkouts: View {
    let week: WeekReport
    let before: WeekReport

    var body: some View {
        Section {
            HStack(alignment: .top) {
                WeekTile(title: "Workouts", value: "\(week.workouts.count)", before: "\(before.workouts.count)")
                WeekTile(title: "Time", value: duration(week.workoutSeconds), before: duration(before.workoutSeconds))
                WeekTile(title: "Calories", value: Int(week.workoutCalories).formatted(), before: Int(before.workoutCalories).formatted())
            }
            .padding(.vertical, 4)
            ForEach(week.workouts.reversed()) { workout in
                LabeledContent {
                    Text("effort \(workout.effort.formatted(.number.precision(.fractionLength(1))))")
                } label: {
                    Text(workout.kind.title)
                    Text("\(workout.start.formatted(.dateTime.weekday(.abbreviated).hour().minute())), \(duration(workout.seconds))")
                }
            }
        } header: {
            Text("Workouts")
        } footer: {
            Text("\"Before\" is the week before.")
        }
    }
}

private struct WeekEffort: View {
    let week: WeekReport

    var body: some View {
        let aim = week.target
        Section {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Daily average").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        if let average = week.averageEffort {
                            Text(average, format: .number.precision(.fractionLength(1)))
                                .font(.title.weight(.semibold)).fontDesign(.rounded)
                            Text("of 21").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                        } else {
                            Text("–").font(.title.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                }
                EffortBars(days: week.days.map(\.effort), domain: week.start...week.end, legend: week.wholeDay)
                    .frame(height: 190)
                    .accessibilityLabel("Effort of each day of the week")
            }
            .padding(.vertical, 6)
            .id("effort")
        } header: {
            Text("Effort")
        } footer: {
            if aim.scored > 0 {
                Text("It matched what your recovery suggested on \(aim.matched) of the \(WeekReport.count(aim.scored, "finished day")) with a recovery score.")
            }
        }
    }
}

private struct WeekAverages: View {
    let week: WeekReport
    let before: WeekReport

    var body: some View {
        Section {
            row("Recovery", "bolt.heart.fill", .green, week.averageRecovery.map(Self.percent), before.averageRecovery.map(Self.percent))
                .id("averages")
            row("Resting heart rate", Metric.heartRate.symbol, Metric.heartRate.color, week.averageResting.map(Self.beats), before.averageResting.map(Self.beats))
            row("Sleep a night", Metric.sleep.symbol, Metric.sleep.color, week.averageSleep.map(Self.hours), before.averageSleep.map(Self.hours))
            row("Steps a day", Metric.steps.symbol, Metric.steps.color, week.averageSteps.map(Self.whole), before.averageSteps.map(Self.whole))
            row("Calories a day", "bolt.fill", .red, week.averageCalories.map(Self.whole), before.averageCalories.map(Self.whole))
        } header: {
            Text("Averages")
        } footer: {
            Text("The smaller number is the week before. Steps and calories are averaged over finished days.")
        }
    }

    private static func percent(_ value: Double) -> String { "\(Int(value.rounded()))%" }
    private static func beats(_ value: Double) -> String { "\(Int(value.rounded())) bpm" }
    private static func hours(_ value: Double) -> String { duration(value * 3600) }
    private static func whole(_ value: Double) -> String { Int(value.rounded()).formatted() }

    private func row(_ title: String, _ symbol: String, _ color: Color, _ value: String?, _ was: String?) -> some View {
        LabeledContent {
            VStack(alignment: .trailing, spacing: 1) {
                Text(value ?? "–").foregroundStyle(value == nil ? Color.secondary : Color.primary)
                    .fontWeight(.medium).monospacedDigit()
                if let was { Text(was).font(.caption).foregroundStyle(.secondary).monospacedDigit() }
            }
        } label: {
            Label {
                Text(title)
            } icon: {
                Image(systemName: symbol).foregroundStyle(color)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct WeekStrength: View {
    let week: WeekReport

    var body: some View {
        let most = max(week.muscles.map(\.sets).max() ?? 1, 1)
        Section {
            ForEach(week.muscles) { muscle in
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent(muscle.name, value: Self.amount(muscle))
                    GeometryReader { space in
                        Capsule().fill(Color(.tertiarySystemFill))
                            .overlay(alignment: .leading) {
                                Capsule().fill(Color.purple.gradient)
                                    .frame(width: space.size.width * CGFloat(muscle.sets) / CGFloat(most))
                            }
                    }
                    .frame(height: 6)
                    .accessibilityHidden(true)
                }
                .padding(.vertical, 2)
            }
            ForEach(week.bests) { best in
                LabeledContent {
                    Text(best.set.text)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(Exercise.title(best.exercise))
                            Text("New best").font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "trophy.fill").foregroundStyle(.yellow)
                    }
                }
            }
        } header: {
            Text("Strength, sets for each muscle group")
        } footer: {
            Text(week.untrained.isEmpty ? "Every group had a set."
                 : "Nothing for \(WeekReport.list(week.untrained.map { $0.lowercased() })).")
        }
    }

    /// "12 sets, 6,480 kg", or the sets alone where no weight was noted
    private static func amount(_ muscle: WeekReport.Muscle) -> String {
        let sets = WeekReport.count(muscle.sets, "set")
        return muscle.volume > 0 ? "\(sets), \(Int(muscle.volume.rounded()).formatted()) kg" : sets
    }
}

/// A notification when a week is over. It is made on this iPhone: there is no server behind it.
enum WeekReminder {
    private static let id = "week-report"

    /// The weekday a week starts on, in words.
    static var dayName: String {
        let calendar = Calendar.current
        let names = calendar.weekdaySymbols
        return names.isEmpty ? "the first day" : names[(calendar.firstWeekday - 1 + names.count) % names.count]
    }

    static func isOn() async -> Bool {
        await UNUserNotificationCenter.current().pendingNotificationRequests().contains { $0.identifier == id }
    }

    /// Asks for notifications if that hasn't been done yet. False when they aren't allowed.
    static func turnOn() async -> Bool {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return false }
        let content = UNMutableNotificationContent()
        content.title = "Your week is ready"
        content.body = "Workouts, effort, recovery, sleep and steps of last week, against the week before."
        content.sound = .default
        let calendar = Calendar.current
        var at = DateComponents()
        at.calendar = calendar
        at.weekday = calendar.firstWeekday
        at.hour = 8
        at.minute = 0
        let request = UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: at, repeats: true))
        do {
            try await center.add(request)
            return true
        } catch {
            return false
        }
    }

    static func turnOff() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
    }
}
