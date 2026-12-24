import Foundation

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
        sourceName: String
    ) throws -> [HomeSectionGroup] {
        guard let home = rule.home, home.enabled != false, !home.sections.isEmpty else { return [] }
        let text = try ListParser.decode(data, encodingName: home.encoding)
        let maxSections = min(max(1, home.maxSections ?? 6), 12)

        var groups: [HomeSectionGroup] = []
        for (index, section) in home.sections.prefix(maxSections).enumerated() {
            let parsed = parseSection(section, text: text, siteURL: siteURL, sourceId: sourceId) ?? []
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

    /// 解析一个 section 声明；根为数组且声明了 titlePath 时，每个元素展开为独立栏目
    private static func parseSection(
        _ section: SourceRule.HomeSectionConfig,
        text: String,
        siteURL: URL,
        sourceId: String
    ) -> [(title: String?, items: [HomeItem])]? {
        guard section.type.lowercased() == "json" else { return nil }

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
                if let item = buildItem(row, section: section, siteURL: siteURL, sourceId: sourceId) {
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

    private static func buildItem(
        _ row: [String: Any],
        section: SourceRule.HomeSectionConfig,
        siteURL: URL,
        sourceId: String
    ) -> HomeItem? {
        let values = ListParser.renderFields(
            section.fields,
            rawValueAt: { path in ListParser.value(at: path, in: row) },
            baseURL: siteURL,
            sourceId: sourceId
        )
        guard let title = values["title"] ?? nil, !title.isEmpty else { return nil }

        func render(_ template: String?) -> URL? {
            guard let template, !template.isEmpty else { return nil }
            var rendered = template
            for (key, value) in values {
                if let v = value, !v.isEmpty {
                    rendered = rendered.replacingOccurrences(of: "{\(key)}", with: v)
                }
            }
            return URL(string: rendered)
        }

        let identifier = values["hid"] ?? nil
        return HomeItem(
            id: "\(sourceId)-\(title)-\(identifier ?? UUID().uuidString)",
            title: title,
            posterURL: render(section.posterTemplate),
            detailURL: render(section.detailUrlTemplate),
            note: values["note"] ?? nil,
            score: values["score"] ?? nil
        )
    }
}
