import SwiftUI

@main
struct TorrentSearchApp: App {
    @StateObject private var sourceStore = SourceStore.shared
    @StateObject private var settingsStore = SettingsStore.shared

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(sourceStore)
                .environmentObject(settingsStore)
        }
    }
}
