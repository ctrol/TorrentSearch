import SwiftUI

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

    /// 排序后的结果列表
    private var displayItems: [TorrentItem] {
        switch sortOrder {
        case .relevance:
            return items
        case .seedersDesc:
            return items.sorted { ($0.seeders ?? -1, $0.leechers ?? -1) > ($1.seeders ?? -1, $1.leechers ?? -1) }
        case .leechersDesc:
            return items.sorted { ($0.leechers ?? -1, $0.seeders ?? -1) > ($1.leechers ?? -1, $1.seeders ?? -1) }
        case .sizeDesc:
            return items.sorted { TorrentItem.sizeBytes($0.size ?? "") > TorrentItem.sizeBytes($1.size ?? "") }
        }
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
            .onChange(of: router.searchRequest) { request in
                guard let request else { return }
                let trimmed = request.query.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    query = trimmed
                    startSearch()
                }
                // 消费请求，避免重复触发
                router.searchRequest = nil
            }
        }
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
            HStack(spacing: 10) {
                Text(statusMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if !items.isEmpty {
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
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.arrow.down")
                            Text(sortOrder.rawValue)
                        }
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                    }
                }
                if !sourceErrors.isEmpty {
                    Button("失败详情") {
                        showErrors = true
                    }
                    .font(.footnote.weight(.medium))
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 6)
        }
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
        } else {
            List {
                ForEach(displayItems) { item in
                    TorrentRow(item: item) {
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
        showToast("已复制磁力链接")
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func showToast(_ text: String) {
        toast = text
        Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if toast == text { toast = nil }
        }
    }
}

// MARK: - Row

struct TorrentRow: View {
    let item: TorrentItem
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
                    item.hasMagnet ? "复制磁力" : "无磁力链接",
                    systemImage: item.hasMagnet ? "link" : "link.badge.plus"
                )
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(item.hasMagnet ? .accentColor : .secondary)
            .disabled(!item.hasMagnet)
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
