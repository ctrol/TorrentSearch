import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var sourceStore: SourceStore
    @State private var imageCacheBytes: Int = 0

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("已安装源") {
                        Text("\(sourceStore.sources.count)")
                    }
                    LabeledContent("已启用") {
                        Text("\(sourceStore.enabledSources.count)")
                    }
                } header: {
                    Text("概览")
                }

                Section {
                    NavigationLink("在线模块库") {
                        OnlineModulesView()
                    }
                } header: {
                    Text("模块")
                } footer: {
                    Text("从 GitHub 在线库浏览、安装与更新站源模块，免去手动导入 ZIP。")
                }

                Section {
                    LabeledContent("图片缓存占用") {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(imageCacheBytes), countStyle: .file))
                    }
                    Button("清除图片缓存", role: .destructive) {
                        URLCache.shared.removeAllCachedResponses()
                        refreshCacheUsage()
                    }
                } header: {
                    Text("缓存")
                } footer: {
                    Text("海报等图片会按站点 CDN 的缓存策略保存到本地（最长 30 天），清除后下次浏览将重新下载。")
                        .onAppear { refreshCacheUsage() }
                }

                Section {
                    Toggle("保存搜索历史", isOn: $settingsStore.saveSearchHistory)
                    if !settingsStore.searchHistory.isEmpty {
                        Button("清空历史记录", role: .destructive) {
                            settingsStore.clearHistory()
                        }
                    }
                } header: {
                    Text("搜索历史")
                } footer: {
                    Text("关闭后不再写入新记录；已有记录可手动清空。历史仅保存在本机。")
                }

                Section {
                    LabeledContent("版本", value: AppConstants.appVersion)
                    LabeledContent("支持规则 api", value: "\(AppConstants.maxSupportedAPI)")
                } header: {
                    Text("关于")
                } footer: {
                    Text("本应用负责搜索与复制磁力；实际下载请使用 iTorrent 等客户端。")
                }

                Section {
                    Text("本应用不会把搜索关键词上传到开发者服务器。网络请求仅发往用户启用的站源所声明的域名，并优先使用 HTTPS。搜索历史仅保存在本机。本应用无法对抗网络层面的流量分析；如需更高网络隐私，请使用系统级工具自行配置。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("隐私")
                }

                Section {
                    Text("""
                    本应用仅为技术工具，提供搜索结果的展示与磁力链接的复制功能，不提供任何下载、存储或传播内容的服务，也不运营任何资源站点。

                    用户通过本应用获取的任何链接或信息，均来自第三方公开来源。本应用不对第三方网站的内容、合法性、准确性或可用性作任何保证。

                    用户应遵守所在国家和地区的法律法规，仅将本工具用于合法、正当的目的。因使用本应用或相关站源模块而产生的任何行为与后果，由用户自行承担。开发者不对用户的使用行为承担法律责任。

                    本应用不鼓励、不支持任何侵犯版权或其他违法活动。请勿使用本工具获取或传播未经授权的内容。
                    """)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                } header: {
                    Text("免责声明")
                }

                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        stepRow(1, "在「源管理」导入 ZIP 站源并启用")
                        stepRow(2, "在「搜索」输入关键词，点复制磁力")
                        stepRow(3, "打开 iTorrent，粘贴磁力开始下载")
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
                } header: {
                    Text("使用提示")
                }
            }
            .navigationTitle("我的")
        }
    }

    private func stepRow(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)")
                .font(.caption.weight(.bold))
                .frame(width: 20, height: 20)
                .background(Color.accentColor.opacity(0.15), in: Circle())
                .foregroundStyle(Color.accentColor)
            Text(text)
        }
    }

    private func refreshCacheUsage() {
        imageCacheBytes = URLCache.shared.currentDiskUsage + URLCache.shared.currentMemoryUsage
    }
}
