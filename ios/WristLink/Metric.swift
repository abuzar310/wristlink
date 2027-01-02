import Charts
import SwiftUI

typealias Metric = Reading.Kind

/// How each kind of reading looks and is counted.
extension Reading.Kind: Identifiable {
    var id: UInt8 { rawValue }

    var title: String {
        switch self {
        case .heartRate: "Heart Rate"
        case .steps: "Steps"
        case .distance: "Distance"
        case .floors: "Floors"
        case .sleep: "Sleep"
        }
    }

    var symbol: String {
        switch self {
        case .heartRate: "heart.fill"
        case .steps: "shoeprints.fill"
        case .distance: "point.topleft.down.to.point.bottomright.curvepath.fill"
        case .floors: "figure.stairs"
        case .sleep: "bed.double.fill"
        }
    }

    var color: Color {
        switch self {
        case .heartRate: .pink
        case .steps: .orange
        case .distance: .teal
        case .floors: .blue
        case .sleep: .indigo
        }
    }

    var unit: String {
        switch self {
        case .heartRate: "bpm"
        case .steps: "steps"
        case .distance: "km"
        case .floors: "floors"
        case .sleep: "hr"
        }
    }

    var about: String {
        switch self {
        case .heartRate: "Beats per minute, as the watch measures them through the day. The bars go from the lowest to the highest."
        case .steps: "Steps the watch counted while you wore it."
        case .distance: "How far you walked and ran, worked out by the watch."
        case .floors: "One floor is about three metres up."
        case .sleep: "The time the watch thinks you were asleep. It's an estimate, and has no sleep stages."
        }
    }

    /// The reading in the unit people see: kilometres, hours.
    func shown(_ r: Reading) -> Double {
        switch self {
        case .distance: r.value / 1000
        case .sleep: r.end.timeIntervalSince(r.start) / 3600
        default: r.value
        }
    }

    func text(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(self == .distance ? 1 : 0)))
    }
}

/// Where a chart of the last thirty days has its dates: a week apart, and the last one far enough
/// from the right edge for its label to fit.
func monthTicks(until today: Date, calendar: Calendar = .current) -> [Date] {
    [27, 20, 13, 6].compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
}

/// "7 hr 12 min" with small units, or "3,160 steps".
struct MetricText: View {
    let metric: Metric
    let value: Double?
    var size: Font = .title

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            if let value, metric == .sleep {
                let minutes = Int((value * 60).rounded())
                number("\(minutes / 60)")
                unit("hr")
                if minutes % 60 > 0 {
                    number("\(minutes % 60)")
                    unit("min")
                }
            } else if let value {
                number(metric.text(value))
                unit(metric.unit)
            } else {
                number("–").foregroundStyle(.tertiary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }

    private func number(_ text: String) -> some View {
        Text(text).font(size.weight(.semibold)).fontDesign(.rounded).monospacedDigit().contentTransition(.numericText())
    }

    private func unit(_ text: String) -> some View {
        Text(text).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
    }
}

/// One kind of reading over a day, a week or a month.
struct MetricView: View {
    enum Span: String, CaseIterable, Identifiable {
        case day = "D", week = "W", month = "M"
        var id: Self { self }
        var name: String { self == .day ? "Day" : self == .week ? "Week" : "Month" }
    }

    struct Bar: Identifiable {
        let start: Date
        let low: Double
        let high: Double
        var id: Date { start }
    }

    let metric: Metric
    @State private var span: Span

    init(metric: Metric) {
        self.metric = metric
        _span = State(initialValue: metric == .sleep ? .week : .day)
    }

    private var link = WatchLink.shared

    var body: some View {
        // Read again when readings arrive
        let _ = link.dataVersion
        let range = period
        let found = bars(in: range)
        List {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    if metric != .sleep {
                        Picker("Period", selection: $span) {
                            ForEach(Span.allCases) { Text($0.rawValue).accessibilityLabel($0.name).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    } else {
                        Picker("Period", selection: $span) {
                            ForEach([Span.week, .month]) { Text($0.rawValue).accessibilityLabel($0.name).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    headline(found, range)
                    chart(found, range)
                }
                .padding(.vertical, 6)
            }
            Section("About") { Text(metric.about) }
        }
        .navigationTitle(metric.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var period: DateInterval {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let end = calendar.date(byAdding: .day, value: 1, to: today)!
        let days = span == .day ? 0 : span == .week ? 6 : 29
        return DateInterval(start: calendar.date(byAdding: .day, value: -days, to: today)!, end: end)
    }

    private func bars(in period: DateInterval) -> [Bar] {
        let calendar = Calendar.current
        // Sleep counts for the day someone wakes up on, so it may start the evening before
        let from = metric == .sleep ? period.start.addingTimeInterval(-12 * 3600) : period.start
        let readings = ReadingStore.shared.readings(metric, in: DateInterval(start: from, end: period.end))
        let groups = Dictionary(grouping: readings) { r -> Date in
            let at = metric == .sleep ? r.end : r.start
            return span == .day ? calendar.dateInterval(of: .hour, for: at)!.start : calendar.startOfDay(for: at)
        }
        return groups.filter { $0.key >= period.start }.map { start, group in
            let values = group.map(metric.shown)
            return metric == .heartRate
                ? Bar(start: start, low: values.min()!, high: values.max()!)
                : Bar(start: start, low: 0, high: values.reduce(0, +))
        }
        .sorted { $0.start < $1.start }
    }

    @ViewBuilder private func headline(_ bars: [Bar], _ period: DateInterval) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(metric == .heartRate ? "Range" : span == .day ? "Total" : "Daily average")
                .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            if metric == .heartRate, let low = bars.map(\.low).min(), let high = bars.map(\.high).max() {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(metric.text(low))–\(metric.text(high))").font(.title.weight(.semibold)).fontDesign(.rounded)
                    Text("bpm").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                }
            } else {
                let sum = bars.reduce(0) { $0 + $1.high }
                MetricText(metric: metric, value: bars.isEmpty ? nil : span == .day ? sum : sum / Double(bars.count))
            }
            Text(span == .day ? Date.now.formatted(date: .complete, time: .omitted)
                 : (period.start..<period.end.addingTimeInterval(-1)).formatted(date: .abbreviated, time: .omitted))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func chart(_ bars: [Bar], _ period: DateInterval) -> some View {
        Chart(bars) { bar in
            BarMark(
                x: .value("Time", bar.start, unit: span == .day ? .hour : .day),
                // A single beat still needs some height to be seen
                yStart: .value("From", bar.low),
                yEnd: .value("To", metric == .heartRate ? max(bar.high, bar.low + 1.5) : bar.high),
                width: .ratio(metric == .heartRate ? 0.4 : 0.65)
            )
            .foregroundStyle(metric.color.gradient)
            .cornerRadius(3)
        }
        .chartXScale(domain: period.start...period.end)
        .chartYScale(domain: .automatic(includesZero: metric != .heartRate))
        .chartXAxis {
            switch span {
            case .day: AxisMarks(values: .stride(by: .hour, count: 6)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.hour()) }
            case .week: AxisMarks(values: .stride(by: .day)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true) }
            case .month: AxisMarks(values: monthTicks(until: Calendar.current.startOfDay(for: .now))) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.day().month(.abbreviated)) }
            }
        }
        .frame(height: 240)
        .overlay {
            if bars.isEmpty { Text("No readings").foregroundStyle(.secondary) }
        }
        .animation(.snappy, value: span)
    }
}
