import SwiftUI

struct RootTabView: View {
    @EnvironmentObject private var sourceStore: SourceStore
    @EnvironmentObject private var router: AppRouter
    /// 搜索执行统一走 App 级模型：无论搜索页是否已挂载，调用都立即生效
    @ObservedObject private var searchModel = SearchModel.shared
    @State private var selection = 0
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var showAlert = false

    var body: some View {
        TabView(selection: $selection) {
            HomeView()
                .tabItem {
                    Label("首页", systemImage: "film.stack")
                }
                .tag(0)
            SearchView()
                .tabItem {
                    Label("搜索", systemImage: "magnifyingglass")
                }
                .tag(1)
            SourcesView()
                .tabItem {
                    Label("源管理", systemImage: "square.stack.3d.up")
                }
                .tag(2)
            SettingsView()
                .tabItem {
                    Label("我的", systemImage: "gearshape")
                }
                .tag(3)
        }
        .tint(.accentColor)
        .onChange(of: router.searchRequest) { request in
            guard let request else { return }
            selection = 1
            let q = request.query.trimmingCharacters(in: .whitespacesAndNewlines)
            if !q.isEmpty {
                searchModel.start(q)
            }
            // 消费请求，避免重复触发
            router.searchRequest = nil
        }
        .onOpenURL { url in
            handleIncomingFile(url)
        }
        .alert(alertTitle, isPresented: $showAlert) {
            Button("好", role: .cancel) {}
        } message: {
            Text(alertMessage)
        }
    }

    /// 处理从「文件」App 通过共享菜单导入的站源 ZIP
    private func handleIncomingFile(_ url: URL) {
        do {
            let installed = try sourceStore.importZIP(from: url)
            alertTitle = "导入成功"
            alertMessage = "\(installed.manifest.name)\n版本 \(installed.version) · api \(installed.api)"
        } catch let error as EngineError {
            alertTitle = "导入失败"
            alertMessage = "\(error.localizedDescription)\n\n\(error.diagnosticDetail)"
        } catch {
            alertTitle = "导入失败"
            alertMessage = error.localizedDescription
        }
        showAlert = true
    }
}
