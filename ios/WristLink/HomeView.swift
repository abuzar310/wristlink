import SwiftUI

/// The welcome screen until a watch is connected, then the tabs.
struct HomeView: View {
    enum Tab { case today, workouts, coach, watch }

    private var link = WatchLink.shared
    @State private var tab: Tab

    init() {
        #if DEBUG
        let gym = Demo.screen?.hasPrefix("workout") == true || Demo.screen == "strength" || Demo.screen?.hasPrefix("plan") == true
        let coach = Demo.screen?.hasPrefix("coach") == true
        _tab = State(initialValue: Demo.screen == "watch" ? .watch : gym ? .workouts : coach ? .coach : .today)
        #else
        _tab = State(initialValue: .today)
        #endif
    }

    var body: some View {
        #if DEBUG
        if Demo.screen == "health" {
            NavigationStack { AppleHealthView() }
        } else {
            main
        }
        #else
        main
        #endif
    }

    @ViewBuilder private var main: some View {
        if link.isSetUp {
            TabView(selection: $tab) {
                TodayView { tab = .watch }
                    .tabItem { Label("Today", systemImage: "heart.text.square.fill") }.tag(Tab.today)
                WorkoutsView()
                    .tabItem { Label("Workouts", systemImage: "figure.strengthtraining.traditional") }.tag(Tab.workouts)
                CoachView()
                    .tabItem { Label("Coach", systemImage: "sparkles") }.tag(Tab.coach)
                WatchView()
                    .tabItem { Label { Text("Watch") } icon: { Image(uiImage: WatchGlyph.image) } }.tag(Tab.watch)
            }
        } else {
            WelcomeView()
        }
    }
}

/// Explains what the app does and connects the watch.
struct WelcomeView: View {
    private var link = WatchLink.shared

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                PairArt(link: link.status.isBusy ? .busy : .none, scale: 1.15).padding(.top, 52)
                VStack(spacing: 8) {
                    Text(link.status == .notSetUp ? "Connect Your\nGalaxy Watch" : link.title)
                        .font(.largeTitle.bold()).multilineTextAlignment(.center)
                    if let detail = link.detail {
                        Text(detail).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
                if link.status == .notSetUp {
                    VStack(alignment: .leading, spacing: 22) {
                        Feature("bell.badge.fill", .red, "Notifications and Calls", "See them on your wrist, and answer calls there.")
                        Feature("music.note", .pink, "Music and Camera", "Play, skip and take photos from the watch.")
                        Feature("heart.fill", .green, "Health", "Heart rate, steps, sleep and workouts from the watch, on this iPhone.")
                    }
                    .padding(.horizontal, 8)
                }
            }
            .padding(.horizontal, 28)
            .frame(maxWidth: .infinity)
            .animation(.snappy, value: link.status)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) { ConnectButton().padding(.horizontal, 28).padding(.bottom, 12) }
    }
}

private struct Feature: View {
    let symbol: String
    let color: Color
    let title: String
    let text: String

    init(_ symbol: String, _ color: Color, _ title: String, _ text: String) {
        self.symbol = symbol
        self.color = color
        self.title = title
        self.text = text
    }

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: symbol).font(.title).foregroundStyle(color.gradient).frame(width: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The one button that matters right now, if there is one.
struct ConnectButton: View {
    private var link = WatchLink.shared

    var body: some View {
        switch link.status {
        case .notSetUp, .notFound, .problem:
            Button { link.connectWatch() } label: { wide(link.status == .notSetUp ? "Connect watch" : "Try Again") }
                .modifier(Prominent())
        case .searching:
            Button { link.stopSearching() } label: { wide("Cancel") }
                .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
        case .bluetoothNotAllowed:
            if let settings = URL(string: UIApplication.openSettingsURLString) {
                Link(destination: settings) { wide("Open Settings") }.modifier(Prominent())
            }
        default:
            EmptyView()
        }
    }

    private func wide(_ text: String) -> some View {
        Text(text).fontWeight(.semibold).frame(maxWidth: .infinity).padding(.vertical, 3)
    }
}

/// The main button: Liquid Glass where iOS has it.
struct Prominent: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.buttonStyle(.glassProminent).buttonBorderShape(.capsule).controlSize(.large)
        } else {
            content.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
        }
        #else
        content.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
        #endif
    }
}

extension WatchLink.Status {
    var isBusy: Bool { [.searching, .pairing, .syncing].contains(self) }
    var isLinked: Bool { [.connected, .syncing].contains(self) }
}

extension WatchLink {
    var title: String {
        switch status {
        case .notSetUp: "No Watch Connected"
        case .bluetoothOff: "Bluetooth Is Off"
        case .bluetoothNotAllowed: "Bluetooth Isn't Allowed"
        case .searching: "Looking for Your Watch"
        case .notFound: "No Watch Found"
        case .pairing: "Connecting"
        case .connected: "Connected"
        case .syncing: "Getting Readings"
        case .waiting: "Out of Range"
        case .problem: "That Didn't Work"
        }
    }

    var detail: String? {
        switch status {
        case .notSetUp: "Open WristLink on the watch first. A new watch: tap Connect, then Start Pairing. A watch that was paired with this iPhone before only has to be near."
        case .bluetoothOff: "Turn it on in Control Center."
        case .bluetoothNotAllowed: "Allow Bluetooth for WristLink in Settings."
        case .searching: "Keep WristLink open on the watch. A new watch has to be waiting on Start Pairing."
        case .notFound: "On the watch, open WristLink and tap Reconnect. If the watch is new to this iPhone, tap Connect and Start Pairing instead. If an Android phone is connected to the watch, turn that phone's Bluetooth off first."
        case .pairing: "Tap Pair, then Allow, if this iPhone asks."
        case .waiting: "It connects by itself when the watch is near."
        case .problem(let text): text
        case .connected, .syncing: lastSync.map { "Last sync \($0.formatted(.relative(presentation: .named)))" }
        }
    }
}
