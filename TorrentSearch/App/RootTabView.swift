import SwiftUI

struct RootTabView: View {
    @EnvironmentObject private var sourceStore: SourceStore
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var showAlert = false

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
