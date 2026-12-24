import SwiftUI
import UIKit

struct SearchView: View {
    @EnvironmentObject private var sourceStore: SourceStore
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var router: AppRouter

    /// 结果排序方式
    enum ResultSort: String, CaseIterable, Identifiable {
        case relevance = "默认排序"
        case seedersDesc = "做种最多优先"
        case leechersDesc = "下载最多优先"
        case sizeDesc = "体积最大优先"
        var id: String { rawValue }
    }

    @State private var query = ""
    @State private var items: [TorrentItem] = []
    @State private var sourceErrors: [SourceSearchResult] = []
    @State private var isSearching = false
    @State private var statusMessage: String?
    @State private var toast: String?
    @State private var showHistory = false
    @State private var showErrors = false
    @State private var searchTask: Task<Void, Never>?
    @State private var sortOrder: ResultSort = .relevance
    /// nil = 不限
    @State private var languageFilter: String? = nil
    @State private var qualityFilter: String? = nil
    /// 来源筛选：sourceId，nil = 不限
    @State private var sourceFilter: String? = nil
    @State private var copiedItemId: String?

    /// 当前结果里出现过的语言标签（有才显示筛选）
    private var availableLanguages: [String] {
        Array(Set(items.compactMap(\.language))).sorted()
    }

    /// 当前结果里出现过的清晰度标签
    private var availableQualities: [String] {
        Array(Set(items.compactMap(\.quality))).sorted()
    }

    /// 当前结果里出现过的来源（sourceId -> sourceName），保留首次出现顺序
    private var availableSources: [(id: String, name: String)] {
        var seen = Set<String>()
        var list: [(id: String, name: String)] = []
        for item in items where seen.insert(item.sourceId).inserted {
            list.append((item.sourceId, item.sourceName))
        }
        return list
    }

    /// 筛选 + 排序后的结果列表
    private var displayItems: [TorrentItem] {
        var list = items
        if let languageFilter {
            list = list.filter { $0.language == languageFilter }
        }
        if let qualityFilter {
            list = list.filter { $0.quality == qualityFilter }
        }
        if let sourceFilter {
            list = list.filter { $0.sourceId == sourceFilter }
        }
        switch sortOrder {
        case .relevance:
            break
        case .seedersDesc:
            list.sort { ($0.seeders ?? -1, $0.leechers ?? -1) > ($1.seeders ?? -1, $1.leechers ?? -1) }
        case .leechersDesc:
            list.sort { ($0.leechers ?? -1, $0.seeders ?? -1) > ($1.leechers ?? -1, $1.seeders ?? -1) }
        case .sizeDesc:
            list.sort { TorrentItem.sizeBytes($0.size ?? "") > TorrentItem.sizeBytes($1.size ?? "") }
        }
        return list
    }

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
            .onChange(of: router.searchRequest) { _ in
                consumeSearchRequest()
            }
            // TabView 懒加载：首次切到搜索 Tab 时本视图尚未挂载，
            // onChange 感知不到之前发出的请求，onAppear 里补一次消费
            .onAppear {
                consumeSearchRequest()
            }
        }
    }

    /// 消费 router 的待搜请求并立即执行搜索；无请求时不动作
    private func consumeSearchRequest() {
        guard let request = router.searchRequest else { return }
        let trimmed = request.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            query = trimmed
            startSearch()
        }
        // 消费请求，避免重复触发
        router.searchRequest = nil
    }

    // MARK: - Search bar

    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("输入关键词", text: $query)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit { startSearch() }
                if !query.isEmpty {
                    Button {
                        query = ""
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
                startSearch()
            } label: {
                Group {
                    if isSearching {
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
            .disabled(!canSearch)
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
    }

    private var canSearch: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSearching
    }

    // MARK: - Status

    @ViewBuilder
    private var statusBar: some View {
        if let statusMessage {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Text(filterAwareStatus(statusMessage))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    if !sourceErrors.isEmpty {
                        Button("失败详情") {
                            showErrors = true
                        }
                        .font(.footnote.weight(.medium))
                    }
                }
                if !items.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            // 排序
                            Menu {
                                ForEach(ResultSort.allCases) { option in
                                    Button {
                                        sortOrder = option
                                    } label: {
                                        if option == sortOrder {
                                            Label(option.rawValue, systemImage: "checkmark")
                                        } else {
                                            Text(option.rawValue)
                                        }
                                    }
                                }
                            } label: {
                                filterChip(
                                    title: sortOrder.rawValue,
                                    systemImage: "arrow.up.arrow.down",
                                    active: sortOrder != .relevance
                                )
                            }

                            // 清晰度（结果中出现过才显示）
                            if !availableQualities.isEmpty {
                                Menu {
                                    Button("全部清晰度") { qualityFilter = nil }
                                    ForEach(availableQualities, id: \.self) { q in
                                        Button {
                                            qualityFilter = q
                                        } label: {
                                            if qualityFilter == q {
                                                Label(q, systemImage: "checkmark")
                                            } else {
                                                Text(q)
                                            }
                                        }
                                    }
                                } label: {
                                    filterChip(
                                        title: qualityFilter ?? "清晰度",
                                        systemImage: "film",
                                        active: qualityFilter != nil
                                    )
                                }
                            }

                            // 语言
                            if !availableLanguages.isEmpty {
                                Menu {
                                    Button("全部语言") { languageFilter = nil }
                                    ForEach(availableLanguages, id: \.self) { lang in
                                        Button {
                                            languageFilter = lang
                                        } label: {
                                            if languageFilter == lang {
                                                Label(lang, systemImage: "checkmark")
                                            } else {
                                                Text(lang)
                                            }
                                        }
                                    }
                                } label: {
                                    filterChip(
                                        title: languageFilter ?? "语言",
                                        systemImage: "character.bubble",
                                        active: languageFilter != nil
                                    )
                                }
                            }
                            // 来源（结果中出现过且多于 1 个源才显示）
                            if availableSources.count > 1 {
                                Menu {
                                    Button("全部来源") { sourceFilter = nil }
                                    ForEach(availableSources, id: \.id) { src in
                                        Button {
                                            sourceFilter = src.id
                                        } label: {
                                            if sourceFilter == src.id {
                                                Label(src.name, systemImage: "checkmark")
                                            } else {
                                                Text(src.name)
                                            }
                                        }
                                    }
                                } label: {
                                    let active = sourceFilter != nil
                                    let name = availableSources.first { $0.id == sourceFilter }?.name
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

    private func filterAwareStatus(_ base: String) -> String {
        let filtered = displayItems.count
        let total = items.count
        if (languageFilter != nil || qualityFilter != nil || sourceFilter != nil), total != filtered {
            return "\(base) · 筛选后 \(filtered) 条"
        }
        return base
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
        if isSearching && items.isEmpty {
            VStack(spacing: 16) {
                ProgressView()
                Text("正在搜索…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if items.isEmpty {
            emptyState
        } else if displayItems.isEmpty {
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
                    languageFilter = nil
                    qualityFilter = nil
                    sourceFilter = nil
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(displayItems) { item in
                    TorrentRow(item: item, justCopied: copiedItemId == item.id) {
                        copyMagnet(item)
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
            } else if statusMessage != nil {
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
                                query = h
                                showHistory = false
                                startSearch()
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
                ForEach(sourceErrors, id: \.sourceId) { r in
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
                        let text = sourceErrors.compactMap { r -> String? in
                            guard let e = r.error else { return nil }
                            return "[\(r.sourceId)] \(e.localizedDescription)\n\(e.diagnosticDetail)"
                        }.joined(separator: "\n\n")
                        Clipboard.copy(text)
                        showToast("已复制诊断信息")
                    }
                    .disabled(sourceErrors.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - Actions

    private func startSearch() {
        searchTask?.cancel()
        searchTask = Task { await runSearch() }
    }

    private func runSearch() async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }

        let enabled = sourceStore.enabledSources
        guard !enabled.isEmpty else {
            statusMessage = EngineError.noEnabledSources.errorDescription
            items = []
            sourceErrors = []
            return
        }

        isSearching = true
        statusMessage = nil
        items = []
        sourceErrors = []
        languageFilter = nil
        qualityFilter = nil
        sourceFilter = nil
        copiedItemId = nil
        settingsStore.addHistory(q)

        var rules: [String: SourceRule] = [:]
        for s in enabled {
            do {
                rules[s.manifest.id] = try sourceStore.rule(for: s)
            } catch let error as EngineError {
                sourceErrors.append(
                    SourceSearchResult(
                        sourceId: s.manifest.id,
                        sourceName: s.manifest.name,
                        items: [],
                        error: error
                    )
                )
            } catch {
                sourceErrors.append(
                    SourceSearchResult(
                        sourceId: s.manifest.id,
                        sourceName: s.manifest.name,
                        items: [],
                        error: .sslError(detail: error.localizedDescription)
                    )
                )
            }
        }

        let results = await SearchService.shared.search(
            query: q,
            sources: enabled.filter { rules[$0.manifest.id] != nil },
            rules: rules
        )

        if Task.isCancelled {
            isSearching = false
            return
        }

        var all: [TorrentItem] = []
        var failures = sourceErrors
        var successCount = 0
        for r in results {
            if r.error != nil {
                failures.append(r)
            } else {
                successCount += 1
                all.append(contentsOf: r.items)
            }
        }

        // 去重（同 magnet 优先保留）
        var seen = Set<String>()
        var unique: [TorrentItem] = []
        for item in all {
            let key = item.magnet?.lowercased() ?? item.id
            if seen.insert(key).inserted {
                unique.append(item)
            }
        }

        items = unique
        sourceErrors = failures

        if successCount == 0 && unique.isEmpty {
            statusMessage = failures.isEmpty
                ? "未返回结果"
                : "全部源失败（\(failures.count)）"
        } else if failures.isEmpty {
            statusMessage = "\(successCount) 个源 · \(unique.count) 条结果"
        } else {
            statusMessage = "\(successCount) 成功 / \(failures.count) 失败 · \(unique.count) 条"
        }
        isSearching = false
    }

    private func copyMagnet(_ item: TorrentItem) {
        guard let magnet = item.magnet, item.hasMagnet else {
            showToast("无有效磁力链接")
            return
        }
        Clipboard.copy(magnet)
        copiedItemId = item.id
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
            if copiedItemId == item.id { copiedItemId = nil }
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
                    justCopied ? "已复制" : (item.hasMagnet ? "复制磁力" : "无磁力链接"),
                    systemImage: justCopied ? "checkmark.circle.fill" : (item.hasMagnet ? "link" : "link.badge.plus")
                )
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(justCopied ? .green : (item.hasMagnet ? .accentColor : .secondary))
            .disabled(!item.hasMagnet)
            .animation(.easeInOut(duration: 0.2), value: justCopied)
        }
        .padding(14)
        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(AppTheme.subtleBorder, lineWidth: 1)
        )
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
