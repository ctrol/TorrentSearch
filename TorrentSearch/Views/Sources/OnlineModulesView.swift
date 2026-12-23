import SwiftUI

/// 在线模块库：从仓库 Module/index.json 拉取清单，一键下载安装
struct OnlineModulesView: View {
    @EnvironmentObject private var sourceStore: SourceStore
    @Environment(\.dismiss) private var dismiss

    @State private var entries: [OnlineModuleEntry] = []
    @State private var updated: String?
    @State private var isLoading = false
    @State private var installingId: String?
    @State private var message: String?

    var body: some View {
        Group {
            if isLoading {
                ProgressView("正在获取在线模块列表…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if entries.isEmpty {
                ContentUnavailableView(
                    "暂无在线模块",
                    systemImage: "cloud.slash",
                    description: Text(message ?? "清单不可用，可稍后重试或手动导入 ZIP。")
                )
            } else {
                List {
                    if let updated {
                        Section {
                            Text("清单更新时间：\(updated)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Section {
                        ForEach(entries) { entry in
                            entryRow(entry)
                        }
                    } footer: {
                        Text("安装等同导入对应 ZIP；同 id 再次安装会覆盖更新。")
                            .font(.caption)
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("在线模块库")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("完成") { dismiss() }
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .task { if entries.isEmpty { await load() } }
    }

    private func entryRow(_ entry: OnlineModuleEntry) -> some View {
        let installed = sourceStore.sources.first { $0.manifest.id == entry.id }
        let installedVersion = installed?.manifest.version
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(entry.name)
                        .font(.headline)
                    Text("v\(entry.version) · api \(entry.api)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let desc = entry.description, !desc.isEmpty {
                    Text(desc)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if let installedVersion {
                    Text(installedVersion == entry.version ? "已安装" : "已安装 v\(installedVersion)，可更新")
                        .font(.caption2)
                        .foregroundStyle(installedVersion == entry.version ? AppTheme.success : AppTheme.accent)
                }
            }
            Spacer()
            Button {
                Task { await install(entry) }
            } label: {
                if installingId == entry.id {
                    ProgressView().controlSize(.small)
                } else {
                    Text(installedVersion == entry.version ? "重装" : (installedVersion == nil ? "安装" : "更新"))
                        .font(.subheadline.weight(.medium))
                }
            }
            .buttonStyle(.bordered)
            .disabled(installingId != nil)
        }
        .padding(.vertical, 4)
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let index = try await OnlineModuleService.fetchIndex()
            entries = index.modules
            updated = index.updated
            message = nil
        } catch {
            entries = []
            message = error.localizedDescription
        }
    }

    private func install(_ entry: OnlineModuleEntry) async {
        installingId = entry.id
        defer { installingId = nil }
        do {
            let zipURL = try await OnlineModuleService.downloadZIP(of: entry)
            defer { try? FileManager.default.removeItem(at: zipURL) }
            let installed = try sourceStore.importZIP(from: zipURL)
            await load()
            message = "已安装 \(installed.manifest.name) v\(installed.version)"
        } catch {
            message = "安装失败：\(error.localizedDescription)"
        }
    }
}
