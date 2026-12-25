import SwiftUI
import UIKit

struct SearchView: View {
    @EnvironmentObject private var sourceStore: SourceStore
    @EnvironmentObject private var settingsStore: SettingsStore

    /// 搜索状态与执行统一放在 App 级 SearchModel，视图只负责渲染与交互；
    /// 是否有新的路由请求由 RootTabView 处理，本视图不做任何监听消费
    @ObservedObject private var model = SearchModel.shared

    @State private var toast: String?
    @State private var showHistory = false
    @State private var showErrors = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchBar
                statusBar
                content
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if settingsStore.saveSearchHistory && !settingsStore.searchHistory.isEmpty {
                        Button {
                            showHistory = true
                        } label: {
                            Image(systemName: "clock.arrow.circlepath")
                        }
                        .accessibilityLabel("搜索历史")
                    }
                }
            }
            .toast($toast)
            .sheet(isPresented: $showHistory) {
                historySheet
            }
            .sheet(isPresented: $showErrors) {
                errorsSheet
            }
        }
    }

    // MARK: - Search bar

    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("输入关键词", text: $model.query)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit { model.start() }
                if !model.query.isEmpty {
                    Button {
                        model.query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("清除")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            Button {
                model.start()
            } label: {
                Group {
                    if model.isSearching {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text("搜索")
                            .fontWeight(.semibold)
                    }
                }
                .frame(minWidth: 56)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!model.canSearch)
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
    }

    // MARK: - Status

    @ViewBuilder
    private var statusBar: some View {
        if let statusMessage = model.statusMessage {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Text(model.filterAwareStatus(statusMessage))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if model.magnetResolvingCount > 0 {
                        HStack(spacing: 4) {
                            ProgressView()
                                .controlSize(.mini)
                            Text("磁力补全中 \(model.magnetResolvingCount)")
                        }
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 8)
                    if !model.sourceErrors.isEmpty {
                        Button("失败详情") {
                            showErrors = true
                        }
                        .font(.footnote.weight(.medium))
                    }
                }
                if !model.items.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            // 排序
                            Menu {
                                ForEach(ResultSort.allCases) { option in
                                    Button {
                                        model.sortOrder = option
                                    } label: {
                                        if option == model.sortOrder {
                                            Label(option.rawValue, systemImage: "checkmark")
                                        } else {
                                            Text(option.rawValue)
                                        }
                                    }
                                }
                            } label: {
                                filterChip(
                                    title: model.sortOrder.rawValue,
                                    systemImage: "arrow.up.arrow.down",
                                    active: model.sortOrder != .relevance
                                )
                            }

                            // 清晰度（结果中出现过才显示）
                            if !model.availableQualities.isEmpty {
                                Menu {
                                    Button("全部清晰度") { model.qualityFilter = nil }
                                    ForEach(model.availableQualities, id: \.self) { q in
                                        Button {
                                            model.qualityFilter = q
                                        } label: {
                                            if model.qualityFilter == q {
                                                Label(q, systemImage: "checkmark")
                                            } else {
                                                Text(q)
                                            }
                                        }
                                    }
                                } label: {
                                    filterChip(
                                        title: model.qualityFilter ?? "清晰度",
                                        systemImage: "film",
                                        active: model.qualityFilter != nil
                                    )
                                }
                            }

                            // 语言
                            if !model.availableLanguages.isEmpty {
                                Menu {
                                    Button("全部语言") { model.languageFilter = nil }
                                    ForEach(model.availableLanguages, id: \.self) { lang in
                                        Button {
                                            model.languageFilter = lang
                                        } label: {
                                            if model.languageFilter == lang {
                                                Label(lang, systemImage: "checkmark")
                                            } else {
                                                Text(lang)
                                            }
                                        }
                                    }
                                } label: {
                                    filterChip(
                                        title: model.languageFilter ?? "语言",
                                        systemImage: "character.bubble",
                                        active: model.languageFilter != nil
                                    )
                                }
                            }
                            // 来源（结果中出现过且多于 1 个源才显示）
                            if model.availableSources.count > 1 {
                                Menu {
                                    Button("全部来源") { model.sourceFilter = nil }
                                    ForEach(model.availableSources, id: \.id) { src in
                                        Button {
                                            model.sourceFilter = src.id
                                        } label: {
                                            if model.sourceFilter == src.id {
                                                Label(src.name, systemImage: "checkmark")
                                            } else {
                                                Text(src.name)
                                            }
                                        }
                                    }
                                } label: {
                                    let active = model.sourceFilter != nil
                                    let name = model.availableSources.first { $0.id == model.sourceFilter }?.name
                                    filterChip(
                                        title: name ?? "来源",
                                        systemImage: "square.stack.3d.up",
                                        active: active
                                    )
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 6)
        }
    }

    private func filterChip(title: String, systemImage: String, active: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
            Text(title)
        }
        .font(.footnote.weight(.medium))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            (active ? Color.accentColor.opacity(0.15) : AppTheme.cardBackground),
            in: Capsule()
        )
        .foregroundStyle(active ? Color.accentColor : .secondary)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if model.isSearching && model.items.isEmpty {
            VStack(spacing: 16) {
                ProgressView()
                Text("正在搜索…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.items.isEmpty {
            emptyState
        } else if model.displayItems.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(.secondary)
                Text("没有符合筛选条件的结果")
                    .font(.headline)
                Text("可尝试清除语言、清晰度或来源筛选")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button("清除筛选") {
                    model.languageFilter = nil
                    model.qualityFilter = nil
                    model.sourceFilter = nil
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(model.displayItems) { item in
                    TorrentRow(
                        item: item,
                        justCopied: model.copiedItemId == item.id,
                        canResolve: !item.hasMagnet && item.resolveUrl != nil,
                        isResolving: !item.hasMagnet && item.resolveUrl != nil && model.magnetResolvingCount > 0
                    ) {
                        Task { await copyMagnet(item) }
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: sourceStore.enabledSources.isEmpty ? "square.stack.3d.up.slash" : "magnifyingglass")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.secondary)
            if sourceStore.enabledSources.isEmpty {
                Text("还没有启用的站源")
                    .font(.headline)
                Text("请到「源管理」导入 ZIP 模块并打开开关")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else if model.statusMessage != nil {
                Text("没有找到结果")
                    .font(.headline)
                Text("可换个关键词，或查看失败源详情")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Text("输入关键词开始搜索")
                    .font(.headline)
                Text("结果来自你启用的站源模块")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Sheets

    private var historySheet: some View {
        NavigationStack {
            Group {
                if settingsStore.searchHistory.isEmpty {
                    ContentUnavailableView("暂无历史", systemImage: "clock")
                } else {
                    List {
                        ForEach(settingsStore.searchHistory, id: \.self) { h in
                            Button {
                                showHistory = false
                                model.start(h)
                            } label: {
                                Label(h, systemImage: "magnifyingglass")
                                    .foregroundStyle(.primary)
                            }
                        }
                        .onDelete { indexSet in
                            var list = settingsStore.searchHistory
                            list.remove(atOffsets: indexSet)
                            settingsStore.searchHistory = list
                        }
                    }
                }
            }
            .navigationTitle("搜索历史")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showHistory = false }
                }
                ToolbarItem(placement: .destructiveAction) {
                    if !settingsStore.searchHistory.isEmpty {
                        Button("清空") { settingsStore.clearHistory() }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var errorsSheet: some View {
        NavigationStack {
            List {
                ForEach(model.sourceErrors, id: \.sourceId) { r in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(r.sourceName)
                            .font(.headline)
                        if let err = r.error {
                            Text(err.localizedDescription)
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.danger)
                            Text(err.diagnosticDetail)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("失败的源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showErrors = false }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("复制全部") {
                        let text = model.sourceErrors.compactMap { r -> String? in
                            guard let e = r.error else { return nil }
                            return "[\(r.sourceId)] \(e.localizedDescription)\n\(e.diagnosticDetail)"
                        }.joined(separator: "\n\n")
                        Clipboard.copy(text)
                        showToast("已复制诊断信息")
                    }
                    .disabled(model.sourceErrors.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - Actions

    @MainActor
    private func copyMagnet(_ item: TorrentItem) async {
        var resolved = item
        if !resolved.hasMagnet, let url = resolved.resolveUrl, !url.isEmpty {
            if let magnet = await model.resolveMagnetNow(for: resolved) {
                resolved.magnet = magnet
            }
        }
        guard let magnet = resolved.magnet, resolved.hasMagnet else {
            showToast("该资源暂未解析出磁力链接")
            return
        }
        Clipboard.copy(magnet)
        model.copiedItemId = item.id
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        showToast("已复制，可到 iTorrent 粘贴下载", duration: 2.4)

        // 若系统已有可处理 magnet 的 App，尝试唤起（失败则静默）
        if let url = URL(string: magnet) {
            Task { @MainActor in
                await UIApplication.shared.open(url, options: [:])
            }
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if model.copiedItemId == item.id { model.copiedItemId = nil }
        }
    }

    private func showToast(_ text: String, duration: Double = 1.6) {
        toast = text
        Task {
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            if toast == text { toast = nil }
        }
    }
}

// MARK: - Row

struct TorrentRow: View {
    let item: TorrentItem
    var justCopied: Bool = false
    var canResolve: Bool = false
    var isResolving: Bool = false
    let onCopy: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(item.title)
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                if let size = item.size, !size.isEmpty {
                    metaChip(text: size, systemImage: "internaldrive",
                             foreground: .secondary, background: Color(.systemGray5))
                }
                if let quality = item.quality {
                    metaChip(text: quality, systemImage: "film",
                             foreground: .white, background: Color.blue.opacity(0.85))
                }
                if let language = item.language {
                    metaChip(text: language, systemImage: "character.bubble",
                             foreground: .white, background: Color.purple.opacity(0.85))
                }
                // 站点用 -1 表示未知，视为无数据
                if let seeders = item.seeders, seeders > 0 {
                    metaChip(text: "做种 \(seeders)", systemImage: "arrow.up.circle.fill",
                             foreground: .white, background: Color.green)
                }
                if let leechers = item.leechers, leechers > 0 {
                    metaChip(text: "下载 \(leechers)", systemImage: "arrow.down.circle.fill",
                             foreground: .white, background: Color.orange)
                }
                Text(item.sourceName)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                    .foregroundStyle(Color.accentColor)
                Spacer(minLength: 0)
            }

            Button(action: onCopy) {
                Label(
                    buttonTitle,
                    systemImage: justCopied ? "checkmark.circle.fill" : (item.hasMagnet ? "link" : "link.badge.plus")
                )
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(justCopied ? .green : (item.hasMagnet || canResolve ? .accentColor : .secondary))
            .disabled(!item.hasMagnet && !canResolve)
            .animation(.easeInOut(duration: 0.2), value: justCopied)
        }
        .padding(14)
        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(AppTheme.subtleBorder, lineWidth: 1)
        )
    }

    private var buttonTitle: String {
        if justCopied { return "已复制" }
        if item.hasMagnet { return "复制磁力" }
        if canResolve { return isResolving ? "解析中 · 点此获取" : "获取磁力" }
        return "无磁力链接"
    }

    private func metaChip(
        text: String,
        systemImage: String,
        foreground: Color,
        background: Color
    ) -> some View {
        HStack(spacing: 3) {
            Image(systemName: systemImage)
                .font(.caption2)
            Text(text)
                .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(background, in: Capsule())
        .foregroundStyle(foreground)
    }
}
