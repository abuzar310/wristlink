import SwiftUI
import UIKit

/// Where the screen of the workout that is running on the watch is.
enum LivePage: Hashable { case workout }

extension LiveWorkout {
    /// The watch's colours for the zones, from the lowest up.
    static let zoneColors: [Color] = [.teal, .green, .yellow, .orange, .red]

    var zoneColor: Color { zone >= 1 && zone <= 5 ? Self.zoneColors[zone - 1] : .secondary }

    /// "Zone 3, Cardio", or what else there is to say about the moment.
    var state: String {
        switch phase {
        case .starting: "Starting"
        case .paused: "Paused"
        case .going: zone >= 1 && zone <= 5 ? "Zone \(zone), \(Effort.zoneNames[zone - 1])" : "Below the zones"
        }
    }

}

/// The running time, counted on between the watch's words.
private struct LiveClock: View {
    let workout: LiveWorkout
    let said: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { moment in
            Text(LiveWorkout.clock(workout.elapsed(at: moment.date, since: said))).monospacedDigit()
        }
    }
}

/// On the Workouts tab while a workout runs on the watch.
struct LiveCard: View {
    let workout: LiveWorkout
    let said: Date

    var body: some View {
        Card {
            CardHeader(title: "On the watch now", symbol: "dot.radiowaves.left.and.right", color: .red) { Chevron() }
            HStack(alignment: .center, spacing: 18) {
                VStack(spacing: 0) {
                    Text(workout.heartRate.map { "\($0)" } ?? "–")
                        .font(.system(size: 52, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(workout.heartRate == nil ? Color.secondary : Color.primary)
                        .contentTransition(.numericText())
                    Text("bpm").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                }
                .frame(minWidth: 96)
                VStack(alignment: .leading, spacing: 3) {
                    Text(workout.kind.title).font(.headline)
                    HStack(spacing: 6) {
                        Circle().fill(workout.zoneColor).frame(width: 9, height: 9)
                        Text(workout.state).font(.subheadline)
                    }
                    LiveClock(workout: workout, said: said).font(.subheadline.weight(.medium))
                    Text(facts).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
    }

    private var facts: String {
        var parts = ["\(workout.calories) kcal", "effort \(workout.dayEffort.formatted(.number.precision(.fractionLength(1)))) today"]
        if workout.sets > 0 { parts.append(WeekReport.count(workout.sets, "set")) }
        return parts.joined(separator: ", ")
    }
}

/// The workout on the watch, large enough to read from a bench or a treadmill. It stays lit while it is up.
struct LiveView: View {
    private var link = WatchLink.shared

    var body: some View {
        Group {
            if let workout = link.live {
                content(workout, said: link.liveAt)
            } else {
                ContentUnavailableView {
                    Label("No Workout Right Now", systemImage: "figure.cooldown")
                } description: {
                    Text("Start one on the watch, with this iPhone near. It shows here while it runs, and in Workouts once it is over.")
                }
            }
        }
        .navigationTitle(link.live?.kind.title ?? "Live")
        .navigationBarTitleDisplayMode(.inline)
        // A phone on a treadmill shouldn't go dark in the middle
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func content(_ workout: LiveWorkout, said: Date) -> some View {
        List {
            Section {
                VStack(spacing: 10) {
                    Text(workout.heartRate.map { "\($0)" } ?? "–")
                        .font(.system(size: 112, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(workout.heartRate == nil ? Color.secondary : Color.primary)
                        .contentTransition(.numericText())
                        .minimumScaleFactor(0.6).lineLimit(1)
                    Text(workout.state).font(.title3.weight(.medium))
                    ZoneBar(zone: workout.zone)
                    LiveClock(workout: workout, said: said)
                        .font(.system(size: 44, weight: .medium, design: .rounded))
                        .foregroundStyle(workout.phase == .paused ? Color.secondary : Color.primary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .accessibilityElement(children: .combine)
            }
            Section {
                LabeledContent("Calories", value: "\(workout.calories) kcal")
                LabeledContent("Effort of this workout", value: workout.effort.formatted(.number.precision(.fractionLength(1))))
                LabeledContent("Effort today", value: effortToday(workout))
                if workout.sets > 0 { LabeledContent("Sets", value: "\(workout.sets)") }
                if let rate = workout.averageHeartRate { LabeledContent("Average heart rate", value: "\(rate) bpm") }
                if let rate = workout.maxHeartRate { LabeledContent("Highest heart rate", value: "\(rate) bpm") }
            } footer: {
                Text("While this screen is up, the watch measures every few seconds with its own screen off too, which uses more of its battery. Nothing here is stored: the workout comes over when it ends.")
            }
        }
    }

    /// "10.1 of 13 to 16", or the number alone without a recovery score
    private func effortToday(_ workout: LiveWorkout) -> String {
        let today = workout.dayEffort.formatted(.number.precision(.fractionLength(1)))
        guard let target = workout.target else { return today }
        return target.from <= 0 ? "\(today), keep under \(Int(target.to))" : "\(today) of \(Int(target.from)) to \(Int(target.to))"
    }
}

/// The five zones side by side, the one the heart is in lit.
private struct ZoneBar: View {
    let zone: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...5, id: \.self) { number in
                Capsule()
                    .fill(LiveWorkout.zoneColors[number - 1].opacity(number == zone ? 1 : 0.22))
                    .frame(height: number == zone ? 12 : 8)
            }
        }
        .frame(maxWidth: 260)
        .frame(height: 12)
        .accessibilityHidden(true)
    }
}
