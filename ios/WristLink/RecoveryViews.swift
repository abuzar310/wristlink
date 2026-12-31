import Charts
import SwiftUI

extension Recovery {
    struct Level {
        let advice, symbol: String
        let color: Color
    }

    /// The same limits and words as on the watch.
    static func level(_ score: Int) -> Level {
        switch score {
        case 67...: Level(advice: "Ready for a hard day", symbol: "bolt.fill", color: .green)
        case 34...: Level(advice: "Keep it moderate", symbol: "equal.circle.fill", color: .orange)
        default: Level(advice: "Take it easy", symbol: "bed.double.fill", color: .red)
        }
    }

    /// Why there's no score.
    var missing: String? {
        guard score == nil else { return nil }
        let more = Recovery.nightsNeeded - nightsBefore + (resting == nil ? 1 : 0)
        if resting == nil && nightsBefore >= Recovery.nightsNeeded {
            return "No heart rate from last night yet. It needs the watch on while you sleep, with heart rate set to All the time."
        }
        return "Sleep with the watch on for \(more) more \(more == 1 ? "night" : "nights"), so WristLink learns what's usual for you."
    }
}

/// How rested the body looks today.
struct RecoveryCard: View {
    let recovery: Recovery

    var body: some View {
        Card {
            CardHeader(title: "Recovery", symbol: "bolt.heart.fill", color: .green) { Chevron() }
            if let score = recovery.score {
                let level = Recovery.level(score)
                HStack(spacing: 18) {
                    RecoveryRing(score: score).frame(width: 84)
                    VStack(alignment: .leading, spacing: 6) {
                        Advice(level: level)
                        Text(details).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } else if let missing = recovery.missing {
                Text(missing).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.leading)
    }

    private var details: String {
        var parts: [String] = []
        if let resting = recovery.resting { parts.append("Resting heart rate \(Int(resting.rounded())) bpm") }
        if let hours = recovery.hoursAsleep { parts.append("\(duration(hours * 3600)) asleep") }
        return parts.joined(separator: "\n")
    }
}

private struct Advice: View {
    let level: Recovery.Level

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: level.symbol).foregroundStyle(level.color).accessibilityHidden(true)
            Text(level.advice)
        }
        .font(.headline)
    }
}

private struct RecoveryRing: View {
    let score: Int
    var size: Font = .title3

    var body: some View {
        Rings(rings: [RingValue(id: "recovery", fraction: Double(score) / 100, color: Recovery.level(score).color)], lineWidth: 10)
            .overlay { Text("\(score)%").font(size.bold()).fontDesign(.rounded).monospacedDigit() }
            .accessibilityElement()
            .accessibilityLabel("Recovery \(score) percent")
    }
}

/// Today's recovery, what it comes from, and the last two weeks.
struct RecoveryView: View {
    private var link = WatchLink.shared

    var body: some View {
        // Read again when readings arrive
        let _ = link.dataVersion
        let days = Recovery.history(days: 14, store: .shared)
        List {
            if let today = days.last {
                Section {
                    if let score = today.score {
                        let level = Recovery.level(score)
                        VStack(spacing: 14) {
                            RecoveryRing(score: score, size: .largeTitle).frame(width: 150)
                            Advice(level: level)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                    } else if let missing = today.missing {
                        Text(missing).foregroundStyle(.secondary)
                    }
                }
                Section("Last night") {
                    LabeledContent("Resting heart rate", value: beats(today.resting))
                    LabeledContent("Usual for you", value: beats(today.usual))
                    LabeledContent("Asleep", value: today.hoursAsleep.map { duration($0 * 3600) } ?? "Not recorded")
                }
            }
            if days.contains(where: { $0.score != nil }) {
                Section("Last 14 days") { chart(days).padding(.vertical, 6) }
            }
            Section("About") {
                Text("An estimate from your resting heart rate at night, compared with the two weeks before, and from how long you slept. A higher heart rate than usual or a short night brings it down.")
                Text("It isn't WHOOP's score. WHOOP also uses heart rate variability, which this watch doesn't give to other apps. It's no medical advice.")
            }
            .font(.subheadline)
        }
        .navigationTitle("Recovery")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func beats(_ rate: Double?) -> String { rate.map { "\(Int($0.rounded())) bpm" } ?? "Not known yet" }

    private func chart(_ days: [Recovery]) -> some View {
        Chart(days.filter { $0.score != nil }) { r in
            BarMark(x: .value("Day", r.day, unit: .day), y: .value("Recovery", r.score ?? 0), width: .ratio(0.65))
                .foregroundStyle(Recovery.level(r.score ?? 0).color.gradient)
                .cornerRadius(3)
        }
        .chartXScale(domain: days[0].day...days[days.count - 1].day.addingTimeInterval(24 * 3600))
        .chartYScale(domain: 0...100)
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: 3)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.day().month(.abbreviated)) }
        }
        .chartYAxis {
            AxisMarks(values: [0, 34, 67, 100]) { value in
                AxisGridLine()
                AxisValueLabel { if let n = value.as(Int.self) { Text("\(n)%") } }
            }
        }
        .frame(height: 180)
    }
}
