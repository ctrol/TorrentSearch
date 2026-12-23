import SwiftUI

struct RootTabView: View {
    var body: some View {
        TabView {
            SearchView()
                .tabItem {
                    Label("搜索", systemImage: "magnifyingglass")
                }
            SourcesView()
                .tabItem {
                    Label("源管理", systemImage: "square.stack.3d.up")
                }
            SettingsView()
                .tabItem {
                    Label("我的", systemImage: "gearshape")
                }
        }
        .tint(.accentColor)
    }
}
