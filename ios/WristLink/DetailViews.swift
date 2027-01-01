import SwiftUI

struct AppleHealthView: View {
    private var health = AppleHealth.shared

    var body: some View {
        List {
            Section {
                switch health.state {
                case .off:
                    Text("Copy the watch's heart rate, steps, distance, floors, sleep and workouts into Apple Health.")
                    Button("Turn on") { Task { await health.turnOn() } }
                case .on:
                    Label("New readings go to Apple Health", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Button("Turn off") { health.turnOff() }
                case .denied:
                    Text("Apple Health said no to every kind of reading. In the Health app, tap your picture, Apps, WristLink, and turn them on.")
                    Button("Try again") { Task { await health.turnOn() } }
                case .notInSignature:
                    Text("The tool that installed this app left Apple Health out of its signature, so this app can't write there. Readings still show in WristLink, and Shortcuts can copy them for you.")
                case .failed(let text):
                    Text(text)
                    Button("Try again") { Task { await health.turnOn() } }
                }
            }
            if health.state == .on {
                Section {
                    switch health.workouts {
                    case .on:
                        Label("Workouts go to Apple Health", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        // Counted again whenever one is saved
                        let _ = health.workoutsSaved
                        let waiting = ReadingStore.shared.workoutsNotInAppleHealth().count
                        if waiting > 0 {
                            Text(waiting == 1 ? "1 workout is waiting to be saved there." : "\(waiting) workouts are waiting to be saved there.")
                                .foregroundStyle(.secondary)
                        }
                        if let problem = health.workoutProblem {
                            Text("The last one couldn't be saved. Apple Health said: \(problem)").foregroundStyle(.orange)
                        }
                    case .notAsked:
                        Text("The workouts you record on the watch can go to Apple Health too, and show in Fitness.")
                        Button("Allow Workouts") { Task { await health.allowWorkouts() } }
                    case .denied:
                        Text("Apple Health isn't taking workouts from WristLink. In the Health app, tap your picture, Apps, WristLink, and turn on Workouts.")
                    }
                } header: {
                    Text("Workouts")
                } footer: {
                    Text("A workout goes in with its kind and its times. The heart rate of those minutes is in Apple Health already, as readings. The calories stay in WristLink: the watch counts what your body burns at rest into them, and Apple Health keeps that apart. A workout you paused shows its whole time there, pauses included.")
                }
            }
            if health.state != .on {
                Section("Copy with Shortcuts instead") {
                    Step(1, "In Shortcuts, make a new shortcut and add Get Watch Readings from WristLink.")
                    Step(2, "Add Repeat with Each, so it goes through the Watch Readings.")
                    Step(3, "Inside the repeat, add Log Health Sample. Set the type to Heart Rate, the value to Repeat Item's Value, and the date to its Start.")
                    Step(4, "Do the same again for Steps.")
                    Step(5, "In Automation, run it every day at a time you like, with Run Immediately.")
                }
            }
        }
        .navigationTitle("Apple Health")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct Step: View {
    let number: Int
    let text: String

    init(_ number: Int, _ text: String) {
        self.number = number
        self.text = text
    }

    var body: some View {
        Label { Text(text) } icon: { Image(systemName: "\(number).circle.fill") }
    }
}

/// The watch: how the link is doing, what it shares, and help.
struct WatchView: View {
    private var link = WatchLink.shared
    private var health = AppleHealth.shared
    @State private var askForget = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 14) {
                        PairArt(link: link.status.isLinked ? .linked : link.status.isBusy ? .busy : .none)
                        VStack(spacing: 3) {
                            Text(link.watchName).font(.title2.bold())
                            Label(link.title, systemImage: "circle.fill")
                                .labelStyle(StatusLabel(color: link.status.isLinked ? .green : link.status.isBusy ? .accentColor : .orange))
                            if let detail = link.detail {
                                Text(detail).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            }
                        }
                        // Room for the button's shadow
                        ConnectButton().padding(.horizontal, 12).padding(.bottom, 12)
                    }
                    .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))

                Section {
                    LabeledContent {
                        Text(link.sharesNotifications.map { $0 ? "On" : "Off" } ?? "–")
                    } label: { SettingLabel("Notifications", "bell.badge.fill", .red) }
                    NavigationLink { AppleHealthView() } label: {
                        LabeledContent { Text(healthSummary) } label: { SettingLabel("Apple Health", "heart.fill", .pink) }
                    }
                    NavigationLink { HelpView() } label: { SettingLabel("Help", "questionmark", .blue) }
                } footer: {
                    if link.sharesNotifications == false {
                        Text("To turn notifications on: Settings, Bluetooth, tap the i next to the watch, then Share System Notifications.")
                    }
                }
                Section {
                    Button("Forget This Watch", role: .destructive) { askForget = true }
                } footer: {
                    Text("Readings stay on this iPhone and the watch. WristLink has no account and no server. One thing can leave this iPhone: a question you ask the Coach goes to Anthropic with a summary of your readings.")
                }
            }
            .navigationTitle("Watch")
            .confirmationDialog("Forget this watch?", isPresented: $askForget, titleVisibility: .visible) {
                Button("Forget", role: .destructive) { link.forgetWatch() }
            } message: {
                Text("WristLink on this iPhone stops fetching this watch's readings. The ones already here stay, and so does the Bluetooth pairing, so notifications and calls carry on. Connect watch brings the readings back. To part the two for good, also forget the watch in Settings, Bluetooth, and unpair this iPhone in the watch's Bluetooth settings.")
            }
        }
    }

    private var healthSummary: String {
        switch health.state {
        case .on: "On"
        case .off: "Off"
        case .denied: "Not Allowed"
        case .notInSignature: "Needs Shortcuts"
        case .failed: "Problem"
        }
    }
}

private struct StatusLabel: LabelStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.font(.system(size: 8)).foregroundStyle(color)
            configuration.title.font(.subheadline.weight(.medium))
        }
    }
}

/// A row label with its symbol on a colored tile, as in Settings.
struct SettingLabel: View {
    let title: String
    let symbol: String
    let color: Color

    init(_ title: String, _ symbol: String, _ color: Color) {
        self.title = title
        self.symbol = symbol
        self.color = color
    }

    var body: some View {
        Label { Text(title) } icon: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium)).foregroundStyle(.white)
                .frame(width: 29, height: 29)
                .background(color.gradient, in: .rect(cornerRadius: 7, style: .continuous))
        }
    }
}

struct HelpView: View {
    private var link = WatchLink.shared

    var body: some View {
        List {
            Section("If something is missing") {
                Tip("No notifications", "Settings, Bluetooth, tap the i next to the watch, and turn on Share System Notifications.")
                Tip("Calls ring but there's no sound on the watch", "Settings, Bluetooth, and tap the watch so it says Connected.")
                Tip("No heart rate or steps", "On the watch: WristLink, Health sync, Allow sensors. For heart rate choose All the time.")
                Tip("It stopped connecting", "On the watch, open WristLink and tap Reconnect. Then open WristLink here, and tap Connect watch if it's shown. Nothing has to be forgotten for that.")
                Tip("Still not connecting, or one of them has forgotten the other", "Both have to forget each other before they can pair again. Here: Settings, Bluetooth, the i next to the watch, Forget This Device. On the watch: Settings, Connections, Bluetooth, the gear next to this iPhone, Unpair. Then on the watch open WristLink, tap Pair again or Connect, then Start Pairing, and tap Connect watch here.")
            }
            if !link.log.isEmpty {
                Section("What happened lately") {
                    ForEach(Array(link.log.enumerated().reversed()), id: \.offset) { Text($0.element).font(.caption.monospaced()) }
                    ShareLink("Share This List", item: link.log.joined(separator: "\n"))
                }
            }
        }
        .navigationTitle("Help")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct Tip: View {
    let title: String
    let text: String

    init(_ title: String, _ text: String) {
        self.title = title
        self.text = text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(text).font(.footnote).foregroundStyle(.secondary)
        }
    }
}
