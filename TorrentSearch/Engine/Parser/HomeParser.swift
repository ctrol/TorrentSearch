import Foundation
import SwiftSoup

/// 首页推荐条目
struct HomeItem: Identifiable, Hashable {
    let id: String
    let title: String
    let posterURL: URL?
    let detailURL: URL?
    let note: String?
    let score: String?
}

/// 首页推荐栏目（一个源可返回多个栏目）
struct HomeSectionGroup: Identifiable, Hashable {
    let id: String
    let sourceId: String
    let sourceName: String
    let title: String
    let items: [HomeItem]
}

/// 解析规则中的 home 配置，从站点首页提取推荐影视与海报
enum HomeParser {
    static func parse(
        data: Data,
        rule: SourceRule,
        siteURL: URL,
        sourceId: String,
        sourceName: String,
        detailFetcher: ((URL) async -> String?)? = nil
    ) async throws -> [HomeSectionGroup] {
        guard let home = rule.home, home.enabled != false, !home.sections.isEmpty else { return [] }
        let text = try ListParser.decode(data, encodingName: home.encoding)
        let maxSections = min(max(1, home.maxSections ?? 6), 12)

        var groups: [HomeSectionGroup] = []
        for (index, section) in home.sections.prefix(maxSections).enumerated() {
            let parsed = await parseSection(section, text: text, siteURL: siteURL, sourceId: sourceId, detailFetcher: detailFetcher) ?? []
            for (subIndex, entry) in parsed.enumerated() {
                guard !entry.items.isEmpty else { continue }
                let fallbackTitle = section.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let title = entry.title ?? fallbackTitle
                groups.append(
                    HomeSectionGroup(
                        id: "\(sourceId)-\(index)-\(subIndex)-\(title)",
                        sourceId: sourceId,
                        sourceName: sourceName,
                        title: title.isEmpty ? "推荐" : title,
                        items: entry.items
                    )
                )
            }
        }
        return groups
    }

    // MARK: - Section

    /// 解析一个 section 声明；json 根为数组且声明了 titlePath 时，每个元素展开为独立栏目
    private static func parseSection(
        _ section: SourceRule.HomeSectionConfig,
        text: String,
        siteURL: URL,
        sourceId: String,
        detailFetcher: ((URL) async -> String?)?
    ) async -> [(title: String?, items: [HomeItem])]? {
        switch section.type.lowercased() {
        case "html":
            return await parseHTMLSection(section, text: text, siteURL: siteURL, sourceId: sourceId, detailFetcher: detailFetcher)
        case "json":
            return parseJSONSection(section, text: text, siteURL: siteURL, sourceId: sourceId)
        default:
            return nil
        }
    }

    // MARK: - HTML section

    /// html 栏目：section.item 为条目 CSS 选择器，字段用 selector/attr（+ transforms）提取
    private static func parseHTMLSection(
        _ section: SourceRule.HomeSectionConfig,
        text: String,
        siteURL: URL,
        sourceId: String,
        detailFetcher: ((URL) async -> String?)?
    ) async -> [(title: String?, items: [HomeItem])]? {
        guard let itemSelector = section.item?.trimmingCharacters(in: .whitespacesAndNewlines),
              !itemSelector.isEmpty else { return nil }
        guard let doc = try? SwiftSoup.parse(text, siteURL.absoluteString),
              let elements = try? doc.select(itemSelector), !elements.isEmpty() else { return nil }

        let maxItems = min(max(1, section.maxItems ?? 12), 30)
        var items: [HomeItem] = []
        for el in elements.array() {
            let values = ListParser.renderHTMLFields(
                section.fields,
                of: el,
                baseURL: siteURL,
                sourceId: sourceId
            )
            if let item = makeItem(values: values, section: section, sourceId: sourceId) {
                items.append(item)
            }
            if items.count >= maxItems { break }
        }
        guard !items.isEmpty else { return nil }
        if section.posterDetail != nil, let detailFetcher {
            items = await enrichPosters(
                items: items,
                config: section.posterDetail!,
                fetcher: detailFetcher
            )
        }
        return [(title: section.title?.trimmingCharacters(in: .whitespacesAndNewlines), items: items)]
    }

    // MARK: - 详情页海报补全（App 1.3.0+）

    /// 详情页海报内存缓存：detailURL -> 海报 URL，带过期时间，避免重复抓取详情页
    private actor PosterDetailCache {
        private var store: [URL: (poster: URL, expires: Date)] = [:]
        static let ttl: TimeInterval = 6 * 3600

        func poster(for detail: URL) -> URL? {
            guard let hit = store[detail] else { return nil }
            if hit.expires < Date() {
                store.removeValue(forKey: detail)
                return nil
            }
            return hit.poster
        }

        func set(_ poster: URL, for detail: URL) {
            store[detail] = (poster, Date().addingTimeInterval(Self.ttl))
        }
    }

    private static let posterCache = PosterDetailCache()

    /// 对缺少海报但有详情页地址的条目，并发（上限 4）抓详情页提取海报
    private static func enrichPosters(
        items: [HomeItem],
        config: SourceRule.PosterDetailConfig,
        fetcher: @escaping (URL) async -> String?
    ) async -> [HomeItem] {
        var result = items
        let pending = items.indices.filter { items[$0].posterURL == nil && items[$0].detailURL != nil }
        guard !pending.isEmpty else { return result }

        var iterator = pending.makeIterator()
        var remaining = pending.count
        await withTaskGroup(of: (Int, URL?).self) { group in
            var inflight = 0
            func addNext(_ group: inout TaskGroup<(Int, URL?)>) {
                guard let index = iterator.next() else { return }
                let item = items[index]
                group.addTask { (index, await Self.fetchPoster(from: item, config: config, fetcher: fetcher)) }
                inflight += 1
            }
            for _ in 0..<min(4, pending.count) { addNext(&group) }
            inflight = min(4, pending.count)
            for await (index, poster) in group {
                inflight -= 1
                if let poster {
                    result[index] = HomeItem(
                        id: result[index].id,
                        title: result[index].title,
                        posterURL: poster,
                        detailURL: result[index].detailURL,
                        note: result[index].note,
                        score: result[index].score
                    )
                }
                if remaining > 0 { addNext(&group) }
                remaining -= 1
            }
        }
        return result
    }

    private static func fetchPoster(
        from item: HomeItem,
        config: SourceRule.PosterDetailConfig,
        fetcher: @escaping (URL) async -> String?
    ) async -> URL? {
        guard let detail = item.detailURL else { return nil }
        if let cached = await posterCache.poster(for: detail) { return cached }
        guard let html = await fetcher(detail), !html.isEmpty else { return nil }
        guard let doc = try? SwiftSoup.parse(html, detail.absoluteString),
              let el = try? doc.select(config.selector).first() else { return nil }
        let attr = (config.attr ?? "src").lowercased()
        var raw: String?
        if attr == "style" {
            if let style = try? el.attr("style"), !style.isEmpty {
                raw = style
            }
        } else {
            raw = try? el.attr(attr)
        }
        guard var value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        if attr == "style",
           let regex = try? NSRegularExpression(pattern: "url\\(['\"]?([^'\")]+)['\"]?\\)"),
           let match = regex.firstMatch(in: value, options: [], range: NSRange(value.startIndex..., in: value)),
           match.numberOfRanges > 1,
           let r = Range(match.range(at: 1), in: value) {
            value = String(value[r]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !value.isEmpty else { return nil }
        let resolved = URL(string: value, relativeTo: detail)?.absoluteURL
        guard let poster = resolved else { return nil }
        await posterCache.set(poster, for: detail)
        return poster
    }

    // MARK: - JSON section

    private static func parseJSONSection(
        _ section: SourceRule.HomeSectionConfig,
        text: String,
        siteURL: URL,
        sourceId: String
    ) -> [(title: String?, items: [HomeItem])]? {
        // scriptPattern 优先：从内嵌脚本提取 JSON 片段
        let jsonData: Data
        if let pattern = section.scriptPattern, !pattern.isEmpty {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []),
                  let match = regex.firstMatch(
                      in: text, options: [],
                      range: NSRange(text.startIndex..., in: text)
                  ),
                  match.numberOfRanges > 1,
                  let r = Range(match.range(at: 1), in: text) else {
                return nil
            }
            jsonData = String(text[r]).data(using: .utf8) ?? Data()
        } else {
            jsonData = text.data(using: .utf8) ?? Data()
        }
        guard !jsonData.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: jsonData) else { return nil }

        // 定位栏目数组：item 缺省为根本身；根为对象时包装成单元素数组
        let root = ListParser.value(at: section.item ?? "", in: json)
        let sections: [Any]
        switch root {
        case let arr as [Any]: sections = arr
        case let dict as [String: Any]: sections = [dict]
        default: return nil
        }
        guard !sections.isEmpty else { return nil }

        let titlePath = section.titlePath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let maxItems = min(max(1, section.maxItems ?? 12), 30)
        var entries: [(title: String?, items: [HomeItem])] = []

        for element in sections {
            var rows = rows(of: element, rowItem: section.rowItem ?? "")
            // titlePath 指向栏目元素自身的标题字段（如 "ht"），先把列式行中误带的标题字段剔除
            var elementTitle: String?
            if !titlePath.isEmpty, let raw = ListParser.value(at: titlePath, in: element) {
                elementTitle = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            } else if rows.count == 1, !titlePath.isEmpty {
                elementTitle = rows[0][titlePath] as? String
            }
            // 元素里的标题字段是标量，列式转行时会被复制到每行；过滤掉避免污染
            if !titlePath.isEmpty {
                rows = rows.map { $0.filter { $0.key != titlePath } }
            }

            var items: [HomeItem] = []
            for row in rows {
                let values = ListParser.renderFields(
                    section.fields,
                    rawValueAt: { path in ListParser.value(at: path, in: row) },
                    baseURL: siteURL,
                    sourceId: sourceId
                )
                if let item = makeItem(values: values, section: section, sourceId: sourceId) {
                    items.append(item)
                }
                if items.count >= maxItems { break }
            }
            guard !items.isEmpty else { continue }
            entries.append((title: elementTitle, items: items))
        }
        return entries.isEmpty ? nil : entries
    }

    /// 从栏目对象取行数据：列式对象按索引 zip；rowItem 指定嵌套路径
    private static func rows(of element: Any, rowItem: String) -> [[String: Any]] {
        let target = ListParser.value(at: rowItem, in: element)
        switch target {
        case let dict as [String: Any]:
            return ListParser.columnarRows(dict) ?? [dict]
        case let arr as [Any]:
            return arr.compactMap { $0 as? [String: Any] }
        default:
            return []
        }
    }

    /// 用渲染后的字段值组装 HomeItem；评分统一格式化（如 8.699999999999999 → 8.7）
    private static func makeItem(
        values: [String: String?],
        section: SourceRule.HomeSectionConfig,
        sourceId: String
    ) -> HomeItem? {
        guard let title = values["title"] ?? nil, !title.isEmpty else { return nil }

        // data-src 缺失或为空时，用 posterFallback（如 img src）补齐海报字段
        var effectiveValues = values
        if (values["poster"] ?? nil)?.isEmpty ?? true {
            effectiveValues["poster"] = values["posterFallback"] ?? nil
        }

        func render(_ template: String?) -> URL? {
            guard let template, !template.isEmpty else { return nil }
            var rendered = template
            for (key, value) in effectiveValues {
                if let v = value, !v.isEmpty {
                    rendered = rendered.replacingOccurrences(of: "{\(key)}", with: v)
                }
            }
            return URL(string: rendered)
        }

        let identifier = values["hid"] ?? values["link"] ?? nil
        let posterValue = effectiveValues["poster"] ?? nil
        let posterURL = render(section.posterTemplate)
            ?? posterValue.flatMap { $0.isEmpty ? nil : URL(string: $0) }
        let detailURL = render(section.detailUrlTemplate)
            ?? (values["link"] ?? values["detailUrl"] ?? nil).flatMap { $0.isEmpty ? nil : URL(string: $0) }
        return HomeItem(
            id: "\(sourceId)-\(title)-\(identifier ?? UUID().uuidString)",
            title: title,
            posterURL: posterURL,
            detailURL: detailURL,
            note: values["note"] ?? nil,
            score: Self.normalizedScore(values["score"] ?? nil)
        )
    }

    /// 评分格式化：纯数值保留 1 位小数（去除浮点尾差），非数值原样返回
    private static func normalizedScore(_ raw: String?) -> String? {
        guard var score = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !score.isEmpty else { return nil }
        if let value = Double(score), value > 0 {
            score = String(format: "%.1f", value)
        }
        return score
    }
}
