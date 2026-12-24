import SwiftUI

@main
struct TorrentSearchApp: App {
    @StateObject private var sourceStore = SourceStore.shared
    @StateObject private var settingsStore = SettingsStore.shared
    @StateObject private var router = AppRouter()

    init() {
        // 加大共享 URL 缓存：海报等图片受站点 CDN 的 Cache-Control 控制
        //（磁力熊图床为 30 天），更大的磁盘配额可在周期内避免重复下载
        URLCache.shared = URLCache(
            memoryCapacity: 64 * 1024 * 1024,
            diskCapacity: 256 * 1024 * 1024
        )
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(sourceStore)
                .environmentObject(settingsStore)
                .environmentObject(router)
        }
    }
}
