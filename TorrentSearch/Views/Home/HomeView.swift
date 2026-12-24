import SwiftUI

/// 首页：展示各启用源的最新/热门影视（含海报），点击海报直接发起搜索
struct HomeView: View {
    @EnvironmentObject private var sourceStore: SourceStore
    @EnvironmentObject private var router: AppRouter

    @State private var groups: [HomeSectionGroup] = []
    @State private var diagnostics: [String] = []
    @State private var isLoading = false
    @State private var loadedAt: Date?
    @State private var toast: String?
    @State private var homeQuery = ""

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
            .task { await load(force: false) }
            .refreshable { await load(force: true) }
            .toast($toast)
        }
    }

    // MARK: - Search bar

    /// 首页可直接输入并搜索，结果在搜索 Tab 展示
    private var prominentSearchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.95))
                TextField(
                    "",
                    text: $homeQuery,
                    prompt: Text("搜索影视 / 磁力链接").foregroundStyle(.white.opacity(0.7))
                )
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .foregroundStyle(.white)
                .onSubmit { submitHomeSearch() }
                if !homeQuery.isEmpty {
                    Button {
                        homeQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    .accessibilityLabel("清除")
                }
            }
            Button {
                submitHomeSearch()
            } label: {
                Text("搜索")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(.white.opacity(0.22), in: Capsule())
                    .foregroundStyle(.white)
            }
            .disabled(homeQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .opacity(homeQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.55 : 1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            LinearGradient(
                colors: [Color.accentColor, Color.accentColor.opacity(0.75)],
                startPoint: .leading, endPoint: .trailing
            ),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .shadow(color: Color.accentColor.opacity(0.28), radius: 8, y: 3)
        .padding(.horizontal)
        .padding(.bottom, 4)
    }

    private func submitHomeSearch() {
        let q = homeQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        router.requestSearch(query: q)
    }

    // MARK: - Sections

    private var sectionsList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                prominentSearchBar

                ForEach(groups) { group in
                    sectionView(group)
                }

                if !diagnostics.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(diagnostics, id: \.self) { line in
                            Text(line)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                }

                if let loadedAt {
                    Text("更新于 \(loadedAt.formatted(date: .omitted, time: .shortened))")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .padding(.vertical, 10)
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
                Text("\(group.items.count) 部")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(group.items) { item in
                        PosterCard(item: item, sourceId: group.sourceId) {
                            router.requestSearch(query: Self.cleanSearchQuery(item.title))
                        }
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            prominentSearchBar

            Spacer()
            Image(systemName: "film.stack")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("暂无推荐内容")
                .font(.headline)
            if diagnostics.isEmpty {
                Text("导入支持首页推荐的站源后，这里会展示最新影视与海报。\n点击海报即可直接搜索磁力。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(diagnostics, id: \.self) { line in
                        Text(line)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 首页标题常带英文副标题（"泥面人 Clayface"），搜索中文站时去掉英文尾部提升命中率
    private static func cleanSearchQuery(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: "\\p{Script=Han}", options: .regularExpression) != nil else { return trimmed }
        let cleaned = trimmed.replacingOccurrences(
            of: "\\s+[A-Za-z0-9][A-Za-z0-9 .:,'\"\\-]*$",
            with: "",
            options: .regularExpression
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? trimmed : cleaned
    }

    // MARK: - Load

    private func load(force: Bool) async {
        if !force, loadedAt != nil, Date().timeIntervalSince(loadedAt!) < 600 {
            return
        }
        let sources = sourceStore.enabledSources
        guard !sources.isEmpty else { groups = []; diagnostics = []; loadedAt = Date(); return }
        var rules: [String: SourceRule] = [:]
        for source in sources {
            if let rule = try? sourceStore.rule(for: source) {
                rules[source.manifest.id] = rule
            }
        }
        isLoading = true
        defer { isLoading = false }
        let result = await HomeService.shared.fetchHome(sources: sources, rules: rules)
        // 加载中途切换页面会取消本任务：丢弃结果，不更新状态、不弹提示
        guard !Task.isCancelled else { return }
        if result.groups.isEmpty, !groups.isEmpty {
            // 刷新失败但已有内容：保留旧内容，仅提示刷新失败
            diagnostics = result.diagnostics
            toast = "刷新推荐失败，已保留上次内容"
                + (result.diagnostics.isEmpty ? "" : "：\(result.diagnostics.joined(separator: "；"))")
        } else {
            groups = result.groups
            diagnostics = result.diagnostics
            loadedAt = Date()
            // 成功拿到内容后必须清除历史 toast，避免「有内容还报错」的残留提示
            if result.groups.isEmpty {
                toast = result.diagnostics.isEmpty
                    ? "未能获取推荐内容，请检查源是否可用或已登录"
                    : "未能获取推荐内容：\(result.diagnostics.joined(separator: "；"))"
            } else {
                toast = nil
            }
        }
    }
}

/// 海报卡片：图加载失败时用标题首字占位，并自动重试（缓解首页并发加载的偶发失败）
struct PosterCard: View {
    let item: HomeItem
    let sourceId: String
    let onTap: () -> Void

    @State private var failed = false
    @State private var retryCount = 0
    @State private var retryToken = 0
    @State private var loadedImage: UIImage?

    private var cardWidth: CGFloat { 118 }
    private var posterHeight: CGFloat { 164 }

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(.tertiarySystemBackground))
                    if let url = item.posterURL, !failed {
                        Group {
                            if let loadedImage {
                                Image(uiImage: loadedImage)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                            } else {
                                placeholder
                            }
                        }
                        .id(retryToken)
                        .task(id: retryToken) {
                            loadedImage = nil
                            if let image = await SessionPosterLoader.image(url: url, sourceId: sourceId) {
                                loadedImage = image
                            } else {
                                scheduleRetry()
                            }
                        }
                    } else {
                        placeholder
                    }
                }
                .frame(width: cardWidth, height: posterHeight)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if let score = item.score, !score.isEmpty, score != "0" {
                        Text(score)
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.yellow.opacity(0.92), in: Capsule())
                            .foregroundStyle(.black)
                            .padding(5)
                    }
                }

                Text(item.title)
                    .font(.caption.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(width: cardWidth, alignment: .leading)
                    .foregroundStyle(.primary)

                if let note = item.note, !note.isEmpty {
                    Text(note)
                        .font(.caption2)
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                        .frame(width: cardWidth, alignment: .leading)
                }
            }
        }
        .buttonStyle(.plain)
        .onAppear {
            // 复用卡片时重置重试状态，给加载失败过的图新的机会
            if failed, retryCount >= Self.maxRetries {
                retryCount = 0
                failed = false
                retryToken += 1
            }
        }
    }

    private static let maxRetries = 2

    private func scheduleRetry() {
        guard retryCount < Self.maxRetries else {
            failed = true
            return
        }
        retryCount += 1
        let delay: UInt64 = UInt64(retryCount) * 1_200_000_000
        Task {
            try? await Task.sleep(nanoseconds: delay)
            failed = false
            retryToken += 1
        }
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [Color.accentColor.opacity(0.16), Color.accentColor.opacity(0.05)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            VStack(spacing: 8) {
                Text(String(item.title.prefix(1)))
                    .font(.system(size: 40, weight: .bold))
                    .foregroundStyle(Color.accentColor.opacity(0.65))
                Text(item.title)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
