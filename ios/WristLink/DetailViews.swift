import SwiftUI

struct AppleHealthView: View {
    private var health = AppleHealth.shared

    var body: some View {
        List {
            Section {
                switch health.state {
                case .off:
                    Text("Copy the watch's heart rate, steps, distance, floors and sleep into Apple Health.")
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

struct WatchView: View {
    private var link = WatchLink.shared
    @State private var askForget = false

    var body: some View {
        List {
            Section {
                LabeledContent("Watch", value: link.watchName)
                LabeledContent("Notifications", value: link.sharesNotifications.map { $0 ? "Shared" : "Not shared" } ?? "Not connected yet")
            }
            Section("If something is missing") {
                Tip("No notifications", "Settings, Bluetooth, tap the i next to the watch, and turn on Share System Notifications.")
                Tip("Calls ring but there's no sound on the watch", "Settings, Bluetooth, and tap the watch so it says Connected.")
                Tip("No heart rate or steps", "On the watch: WristLink, Health sync, Allow sensors. For heart rate choose All the time.")
                Tip("It stopped connecting", "Forget the watch here and in Settings, Bluetooth. Then connect it again.")
            }
            Section {
                Button("Forget this watch", role: .destructive) { askForget = true }
            }
            if !link.log.isEmpty {
                Section("What happened lately") {
                    ForEach(Array(link.log.enumerated().reversed()), id: \.offset) { Text($0.element).font(.caption.monospaced()) }
                    ShareLink("Share this list", item: link.log.joined(separator: "\n"))
                }
            }
            Section {
                Text("Readings stay on this iPhone and the watch. WristLink has no account and sends nothing to a server.")
            }
            .font(.footnote).foregroundStyle(.secondary)
        }
        .navigationTitle("Watch and help")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Forget this watch?", isPresented: $askForget, titleVisibility: .visible) {
            Button("Forget", role: .destructive) { link.forgetWatch() }
        } message: {
            Text("Readings already on this iPhone stay.")
        }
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
