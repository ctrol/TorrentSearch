import SwiftUI

/// 首页：展示各启用源的最新/热门影视（含海报），点击海报直接发起搜索
struct HomeView: View {
    @EnvironmentObject private var sourceStore: SourceStore
    @EnvironmentObject private var router: AppRouter

    @State private var groups: [HomeSectionGroup] = []
    @State private var isLoading = false
    @State private var loadedAt: Date?
    @State private var toast: String?

    var body: some View {
        NavigationStack {
            Group {
                if isLoading && groups.isEmpty {
                    ProgressView("正在获取推荐…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if groups.isEmpty {
                    emptyState
                } else {
                    sectionsList
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("首页")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await load(force: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isLoading)
                    .accessibilityLabel("刷新推荐")
                }
            }
            .searchShortcutBar { query in
                router.requestSearch(query: query)
            }
            .task { await load(force: false) }
            .refreshable { await load(force: true) }
            .toast($toast)
        }
    }

    // MARK: - Sections

    private var sectionsList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                ForEach(groups) { group in
                    sectionView(group)
                }
                if let loadedAt {
                    Text("更新于 \(loadedAt.formatted(date: .omitted, time: .shortened))")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .padding(.vertical, 12)
        }
    }

    private func sectionView(_ group: HomeSectionGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(group.title)
                    .font(.headline)
                if groups.contains(where: { $0.sourceId != group.sourceId }) {
                    Text(group.sourceName)
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(AppTheme.cardBackground, in: Capsule())
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(group.items) { item in
                        PosterCard(item: item) {
                            router.requestSearch(query: item.title)
                        }
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "film.stack")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("暂无推荐内容")
                .font(.headline)
            Text("导入支持首页推荐的站源后，这里会展示最新影视与海报。\n点击海报即可直接搜索磁力。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("去源管理看看") {
                router.requestSearch(query: "")
            }
            .buttonStyle(.bordered)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Load

    private func load(force: Bool) async {
        if !force, loadedAt != nil, Date().timeIntervalSince(loadedAt!) < 600 {
            return
        }
        let sources = sourceStore.enabledSources
        guard !sources.isEmpty else { groups = []; loadedAt = Date(); return }
        var rules: [String: SourceRule] = [:]
        for source in sources {
            if let rule = try? sourceStore.rule(for: source) {
                rules[source.manifest.id] = rule
            }
        }
        isLoading = true
        defer { isLoading = false }
        let result = await HomeService.shared.fetchHome(sources: sources, rules: rules)
        groups = result.groups
        loadedAt = Date()
        if result.groups.isEmpty {
            toast = "未能获取推荐内容，请检查源是否可用或已登录"
        }
    }
}

/// 顶部直达搜索的快捷栏
private extension View {
    func searchShortcutBar(_ action: @escaping (String) -> Void) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            Button {
                action("")
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    Text("搜索影视 / 磁力")
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(AppTheme.subtleBorder, lineWidth: 1)
                )
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)
        }
    }
}

/// 海报卡片：图加载失败时用标题首字占位
struct PosterCard: View {
    let item: HomeItem
    let onTap: () -> Void

    @State private var failed = false

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(.tertiarySystemBackground))
                    if let url = item.posterURL, !failed {
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                            default:
                                placeholder
                            }
                        }
                    } else {
                        placeholder
                    }
                }
                .frame(width: 104, height: 148)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if let score = item.score, !score.isEmpty, score != "0" {
                        Text(score)
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.yellow.opacity(0.9), in: Capsule())
                            .foregroundStyle(.black)
                            .padding(4)
                    }
                }

                Text(item.title)
                    .font(.caption)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(width: 104, alignment: .leading)
                    .foregroundStyle(.primary)

                if let note = item.note, !note.isEmpty {
                    Text(note)
                        .font(.caption2)
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                        .frame(width: 104, alignment: .leading)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var placeholder: some View {
        VStack(spacing: 6) {
            Text(String(item.title.prefix(1)))
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.secondary)
            Image(systemName: "film")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }
}
