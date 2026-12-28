import Charts
import SwiftUI

struct HomeView: View {
    private var link = WatchLink.shared
    private var health = AppleHealth.shared

    var body: some View {
        NavigationStack {
            List {
                Section { ConnectionCard() }
                if link.isSetUp {
                    TodaySection(version: link.dataVersion)
                    Section {
                        NavigationLink { AppleHealthView() } label: {
                            LabeledContent { Text(healthSummary) } label: { Label("Apple Health", systemImage: "heart.fill") }
                        }
                        NavigationLink { WatchView() } label: {
                            Label("Watch and help", systemImage: "applewatch")
                        }
                    }
                } else {
                    SetupSection()
                }
                if let expires = Signature.expires, expires.timeIntervalSinceNow < 3 * 24 * 3600 {
                    Section {
                        Label("This app stops opening \(expires.formatted(.relative(presentation: .named))). Refresh or install it again before then.",
                              systemImage: "clock.badge.exclamationmark")
                            .font(.footnote)
                    } footer: {
                        Text("Notifications, calls and music on the watch keep working without it.")
                    }
                }
            }
            .navigationTitle("WristLink")
        }
    }

    private var healthSummary: String {
        switch health.state {
        case .on: "On"
        case .off: "Off"
        case .denied: "Not allowed"
        case .notInSignature: "Needs Shortcuts"
        case .failed: "Problem"
        }
    }
}

/// What the watch is doing, and the one button that matters right now.
struct ConnectionCard: View {
    private var link = WatchLink.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 30))
                    .foregroundStyle(tint)
                    .frame(width: 40)
                    .symbolEffect(.pulse, isActive: busy)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
                }
            }
            .accessibilityElement(children: .combine)
            action
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder private var action: some View {
        switch link.status {
        case .notSetUp, .notFound, .problem:
            Button { link.connectWatch() } label: { Text(link.status == .notSetUp ? "Connect watch" : "Try again").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).controlSize(.large)
        case .searching:
            Button("Stop looking") { link.stopSearching() }.buttonStyle(.bordered)
        case .bluetoothNotAllowed:
            if let settings = URL(string: UIApplication.openSettingsURLString) {
                Link(destination: settings) { Text("Open Settings").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).controlSize(.large)
            }
        default:
            EmptyView()
        }
    }

    private var busy: Bool { [.searching, .pairing, .syncing].contains(link.status) }

    private var symbol: String {
        switch link.status {
        case .connected, .syncing: "applewatch.radiowaves.left.and.right"
        case .problem, .notFound: "exclamationmark.triangle.fill"
        case .bluetoothOff, .bluetoothNotAllowed: "antenna.radiowaves.left.and.right.slash"
        default: "applewatch"
        }
    }

    private var tint: Color {
        switch link.status {
        case .connected, .syncing: .green
        case .problem, .notFound, .bluetoothOff, .bluetoothNotAllowed: .orange
        default: .accentColor
        }
    }

    private var title: String {
        switch link.status {
        case .notSetUp: "No watch connected yet"
        case .bluetoothOff: "Bluetooth is off"
        case .bluetoothNotAllowed: "WristLink can't use Bluetooth"
        case .searching: "Looking for your watch…"
        case .notFound: "No watch found"
        case .pairing: "Connecting…"
        case .connected: "\(link.watchName) is connected"
        case .syncing: "Getting readings…"
        case .waiting: "Waiting for \(link.watchName)"
        case .problem: "That didn't work"
        }
    }

    private var detail: String? {
        switch link.status {
        case .notSetUp: "First open WristLink on the watch, tap Connect, then Start Pairing."
        case .bluetoothOff: "Turn it on in Control Center."
        case .bluetoothNotAllowed: "Allow Bluetooth for WristLink in Settings."
        case .searching: "Keep Start Pairing open on the watch."
        case .notFound: "On the watch, open WristLink and tap Start Pairing. If an Android phone is connected to the watch, turn that phone's Bluetooth off first."
        case .pairing: "Tap Pair, then Allow, if this iPhone asks."
        case .waiting: "It connects by itself when the watch is near."
        case .problem(let text): text
        case .connected, .syncing:
            link.sharesNotifications == false
                ? "Notifications are off for the watch. In Settings, Bluetooth, tap the i next to it and turn on Share System Notifications."
                : link.lastSync.map { "Last sync \($0.formatted(.relative(presentation: .named)))" }
        }
    }
}

struct SetupSection: View {
    var body: some View {
        Section("What you get") {
            Label("This iPhone's notifications and calls on the watch", systemImage: "bell.badge")
            Label("Music controls and a camera remote", systemImage: "playpause")
            Label("Heart rate, steps and sleep from the watch", systemImage: "heart")
        }
    }
}

struct TodaySection: View {
    let version: Int

    var body: some View {
        // Read again when readings arrive (version) and when the section is redrawn on a new day
        let today = DateInterval(start: Calendar.current.startOfDay(for: .now), end: .now.addingTimeInterval(60))
        let store = ReadingStore.shared
        let heart = store.readings(.heartRate, in: today)
        let steps = store.total(.steps, in: today)
        let metres = store.total(.distance, in: today)
        let night = DateInterval(start: today.start.addingTimeInterval(-6 * 3600), end: today.end)
        let sleep = store.readings(.sleep, in: night).reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }

        Section {
            if heart.isEmpty && steps == 0 && metres == 0 && sleep == 0 {
                VStack(alignment: .leading, spacing: 4) {
                    Text("No readings yet today")
                    Text("On the watch, open WristLink, tap Health sync, and allow the sensors. The first readings can take a while.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 16) {
                    GridRow {
                        Figure(name: "Steps", value: steps.formatted(.number.precision(.fractionLength(0))), unit: nil)
                        Figure(name: "Distance", value: (metres / 1000).formatted(.number.precision(.fractionLength(1))), unit: "km")
                    }
                    GridRow {
                        Figure(name: "Heart rate", value: heart.last.map { $0.value.formatted(.number.precision(.fractionLength(0))) } ?? "–",
                               unit: "bpm", note: heart.last.map { $0.start.formatted(date: .omitted, time: .shortened) })
                        Figure(name: "Sleep", value: sleep > 0 ? Duration.seconds(sleep).formatted(.units(allowed: [.hours, .minutes], width: .narrow)) : "–", unit: nil)
                    }
                }
                .padding(.vertical, 6)
                if heart.count > 1 { HeartChart(readings: heart, day: today) }
            }
        } header: {
            Text("Today")
        }
        .id(version)
    }
}

private struct Figure: View {
    let name: String
    let value: String
    let unit: String?
    var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.subheadline).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(.title.weight(.semibold)).monospacedDigit()
                if let unit { Text(unit).font(.subheadline).foregroundStyle(.secondary) }
            }
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct HeartChart: View {
    let readings: [Reading]
    let day: DateInterval

    var body: some View {
        Chart(readings, id: \.startMs) { r in
            PointMark(x: .value("Time", r.start), y: .value("Heart rate", r.value))
                .symbolSize(10)
                .foregroundStyle(.red)
        }
        .chartXScale(domain: day.start...day.end)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxisLabel("bpm")
        .frame(height: 150)
        .padding(.vertical, 6)
        .accessibilityLabel("Heart rate today")
    }
}
