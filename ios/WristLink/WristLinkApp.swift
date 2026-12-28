import SwiftUI

@main
struct WristLinkApp: App {
    @Environment(\.scenePhase) private var phase

    init() {
        // Right at launch, also in the background: iOS hands the watch's connection over here
        WatchLink.shared.start()
        #if DEBUG
        Demo.applyIfAsked()
        #endif
    }

    var body: some Scene {
        WindowGroup { HomeView() }
            .onChange(of: phase) { _, now in
                if now == .active { WatchLink.shared.refresh() }
            }
    }
}
