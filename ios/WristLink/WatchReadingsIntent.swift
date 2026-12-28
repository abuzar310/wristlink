import AppIntents
import Foundation

/// "Get Watch Readings" in the Shortcuts app. Followed there by Log Health Sample, it puts the
/// readings in Apple Health even when this app's signature has no HealthKit.
struct WatchReadingsIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Watch Readings"
    static let description = IntentDescription(
        "Gets readings from your watch that Shortcuts hasn't had yet. Heart rate comes as ten-minute averages, steps and distance as hourly totals.")

    @Parameter(title: "Reading", default: .heartRate)
    var kind: WatchReadingKind

    static var parameterSummary: some ParameterSummary { Summary("Get new \(\.$kind) readings from the watch") }

    func perform() async throws -> some IntentResult & ReturnsValue<[WatchReading]> {
        .result(value: ReadingStore.shared.takeForShortcuts(kind.reading).map(WatchReading.init))
    }
}

enum WatchReadingKind: String, AppEnum {
    case heartRate, steps, distance

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Reading"
    static let caseDisplayRepresentations: [WatchReadingKind: DisplayRepresentation] = [
        .heartRate: "Heart Rate", .steps: "Steps", .distance: "Distance (metres)",
    ]

    var reading: Reading.Kind {
        switch self {
        case .heartRate: .heartRate
        case .steps: .steps
        case .distance: .distance
        }
    }
}

struct WatchReading: TransientAppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Watch Reading"

    @Property(title: "Value") var value: Double
    @Property(title: "Start") var start: Date
    @Property(title: "End") var end: Date

    init() {}

    init(_ reading: Reading) {
        self.init()
        value = reading.value
        start = reading.start
        end = reading.end
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(value.formatted(.number.precision(.fractionLength(0))))",
                              subtitle: "\(start.formatted(date: .abbreviated, time: .shortened))")
    }
}
