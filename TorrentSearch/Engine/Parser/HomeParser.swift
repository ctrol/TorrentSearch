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
            guard let items = parseSection(section, text: text, siteURL: siteURL, sourceId: sourceId) else {
                continue
            }
            guard !items.isEmpty else { continue }
            let title = section.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            groups.append(
                HomeSectionGroup(
                    id: "\(sourceId)-\(index)-\(title)",
                    sourceId: sourceId,
                    sourceName: sourceName,
                    title: title.isEmpty ? "推荐" : title,
                    items: items
                )
            )
        }
        return groups
    }

    // MARK: - Section

    private static func parseSection(
        _ section: SourceRule.HomeSectionConfig,
        text: String,
        siteURL: URL,
        sourceId: String
    ) -> [HomeItem]? {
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

        let maxItems = min(max(1, section.maxItems ?? 12), 30)
        var items: [HomeItem] = []
        for element in sections {
            let rows = rows(of: element, rowItem: section.rowItem ?? "")
            for row in rows {
                if let item = buildItem(row, section: section, siteURL: siteURL, sourceId: sourceId) {
                    items.append(item)
                }
                if items.count >= maxItems { break }
            }
            if items.count >= maxItems { break }
        }
        return items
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
