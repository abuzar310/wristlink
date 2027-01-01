import SwiftUI

@main
struct WristLinkApp: App {
    @Environment(\.scenePhase) private var phase

    init() {
        // Right at launch, also in the background: iOS hands the watch's connection over here
        #if DEBUG
        if Demo.applyIfAsked() { return }
        #endif
        WatchLink.shared.start()
    }

    var body: some Scene {
        WindowGroup { HomeView() }
            .onChange(of: phase) { _, now in
                guard now == .active else { return }
                WatchLink.shared.refresh()
                // What couldn't be saved while the iPhone was locked, and a permission changed in the Health app
                Task { await AppleHealth.shared.saveNew() }
            }
    }
}
