import SwiftUI
import Foundation

/// 搜索结果排序方式
enum ResultSort: String, CaseIterable, Identifiable {
    case relevance = "默认排序"
    case seedersDesc = "做种最多优先"
    case leechersDesc = "下载最多优先"
    case sizeDesc = "体积最大优先"
    var id: String { rawValue }
}

/// App 级搜索状态与执行逻辑。
///
/// 搜索的发起与结果不依赖任何视图的挂载/监听时机：首页直达、搜索页按钮、
/// 历史记录都调用 `start()`，由 RootTabView 负责切 Tab，本模型负责执行与存续，
/// 从根本上避免 TabView 懒加载导致的「只跳转不搜索」问题。
@MainActor
final class SearchModel: ObservableObject {
    static let shared = SearchModel()

    // MARK: - 状态

    @Published var query = ""
    @Published var items: [TorrentItem] = []
    @Published var sourceErrors: [SourceSearchResult] = []
    @Published var isSearching = false
    @Published var statusMessage: String?
    @Published var copiedItemId: String?
    /// 后台正在补全磁力的条目数（0 表示已完成）
    @Published var magnetResolvingCount = 0

    /// 排序方式（跨搜索保留）
    @Published var sortOrder: ResultSort = .relevance
    /// nil = 不限（新搜索自动重置）
    @Published var languageFilter: String? = nil
    @Published var qualityFilter: String? = nil
    /// 来源筛选：sourceId，nil = 不限
    @Published var sourceFilter: String? = nil

    private var searchTask: Task<Void, Never>?
    private var magnetTask: Task<Void, Never>?
    private var magnetContext: [String: (source: InstalledSource, rule: SourceRule)] = [:]
    private var searchToken = UUID()

    private init() {}

    // MARK: - 派生数据

    var canSearch: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSearching
    }

    /// 当前结果里出现过的语言标签（有才显示筛选）
    var availableLanguages: [String] {
        Array(Set(items.compactMap(\.language))).sorted()
    }

    /// 当前结果里出现过的清晰度标签
    var availableQualities: [String] {
        Array(Set(items.compactMap(\.quality))).sorted()
    }

    /// 当前结果里出现过的来源（sourceId -> sourceName），保留首次出现顺序
    var availableSources: [(id: String, name: String)] {
        var seen = Set<String>()
        var list: [(id: String, name: String)] = []
        for item in items where seen.insert(item.sourceId).inserted {
            list.append((item.sourceId, item.sourceName))
        }
        return list
    }

    /// 筛选 + 排序后的结果列表
    var displayItems: [TorrentItem] {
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
            list.sort { ($0.leechers ?? -1, $0.seeders ?? -1) > ($1.leechers ?? -1, $1.leechers ?? -1) }
        case .sizeDesc:
            list.sort { TorrentItem.sizeBytes($0.size ?? "") > TorrentItem.sizeBytes($1.size ?? "") }
        }
        return list
    }

    func filterAwareStatus(_ base: String) -> String {
        let filtered = displayItems.count
        let total = items.count
        if (languageFilter != nil || qualityFilter != nil || sourceFilter != nil), total != filtered {
            return "\(base) · 筛选后 \(filtered) 条"
        }
        return base
    }

    // MARK: - 执行

    /// 唯一搜索入口。raw 非空时先写入输入框；空则沿用当前输入框内容。
    func start(_ raw: String? = nil) {
        if let raw {
            query = raw
        }
        searchTask?.cancel()
        magnetTask?.cancel()
        magnetTask = nil
        searchToken = UUID()
        magnetResolvingCount = 0
        searchTask = Task { await runSearch() }
    }

    private func runSearch() async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }

        let sourceStore = SourceStore.shared
        let settingsStore = SettingsStore.shared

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
        magnetContext = [:]
        for s in enabled {
            do {
                let rule = try sourceStore.rule(for: s)
                rules[s.manifest.id] = rule
                magnetContext[s.manifest.id] = (s, rule)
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

        let token = searchToken
        magnetTask = Task { await resolveMagnetsInBackground(token: token) }
    }

    /// 搜索结果先展示，磁力中转页在后台渐进补全，避免串行浏览器请求拖慢首屏
    private func resolveMagnetsInBackground(token: UUID) async {
        var bySource: [String: [TorrentItem]] = [:]
        for item in items where item.resolveUrl != nil && (item.magnet ?? "").isEmpty {
            bySource[item.sourceId, default: []].append(item)
        }
        guard !bySource.isEmpty else { return }
        magnetResolvingCount = bySource.values.reduce(0) { $0 + $1.count }

        for (sourceId, groupItems) in bySource {
            if Task.isCancelled || token != searchToken { return }
            guard let ctx = magnetContext[sourceId],
                  let resolve = ctx.rule.detail?.magnetResolve else {
                magnetResolvingCount = max(0, magnetResolvingCount - groupItems.count)
                continue
            }
            let limit = min(max(1, resolve.maxItems ?? 8), 50)
            let urls = Array(groupItems.prefix(limit).compactMap { $0.resolveUrl })
            let encoding = ctx.rule.detail?.encoding ?? ctx.rule.search.encoding
            let map = await SearchService.shared.resolveMagnetsMap(
                urls: urls,
                resolve: resolve,
                encodingName: encoding,
                rule: ctx.rule,
                source: ctx.source
            )
            if Task.isCancelled || token != searchToken { return }
            applyMagnets(map)
            magnetResolvingCount = max(0, magnetResolvingCount - groupItems.count)
        }
        if token == searchToken { magnetResolvingCount = 0 }
    }

    /// 用户点击「获取磁力」时即时解析单条，成功后直接写回结果
    func resolveMagnetNow(for item: TorrentItem) async -> String? {
        guard let url = item.resolveUrl,
              (item.magnet ?? "").isEmpty,
              let ctx = magnetContext[item.sourceId],
              let resolve = ctx.rule.detail?.magnetResolve else { return nil }
        let encoding = ctx.rule.detail?.encoding ?? ctx.rule.search.encoding
        let map = await SearchService.shared.resolveMagnetsMap(
            urls: [url],
            resolve: resolve,
            encodingName: encoding,
            rule: ctx.rule,
            source: ctx.source
        )
        guard let magnet = map[url] else { return nil }
        applyMagnets([url: magnet])
        return magnet
    }

    private func applyMagnets(_ map: [String: String]) {
        guard !map.isEmpty else { return }
        items = items.map { item in
            guard (item.magnet ?? "").isEmpty,
                  let url = item.resolveUrl,
                  let magnet = map[url] else { return item }
            var copy = item
            copy.magnet = magnet
            return copy
        }
    }
}
