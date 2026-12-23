import SwiftUI

@main
struct TorrentSearchApp: App {
    @StateObject private var sourceStore = SourceStore.shared
    @StateObject private var settingsStore = SettingsStore.shared
    @StateObject private var router = AppRouter()

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(sourceStore)
                .environmentObject(settingsStore)
                .environmentObject(router)
        }
    }
}
