import Foundation
import SwiftSoup

/// 将响应解析为 TorrentItem 列表
enum ListParser {
    static func parse(
        data: Data,
        baseURL: URL,
        rule: SourceRule,
        sourceId: String,
        sourceName: String,
        encodingName: String?
    ) throws -> [TorrentItem] {
        try parseList(
            data: data,
            baseURL: baseURL,
            listRule: rule.list,
            encodingName: encodingName,
            sourceId: sourceId,
            sourceName: sourceName
        )
    }

    /// 解析任意一层列表（搜索页或详情页），titlePrefix 用于在详情条目前拼接父标题；
    /// magnetResolve 声明时为每条条目渲染中转页地址（resolveUrl），供搜索服务第三跳解析磁力
    static func parseList(
        data: Data,
        baseURL: URL,
        listRule: SourceRule.ListConfig,
        encodingName: String?,
        sourceId: String,
        sourceName: String,
        titlePrefix: String? = nil,
        magnetResolve: SourceRule.MagnetResolveConfig? = nil
    ) throws -> [TorrentItem] {
        let responseEncoding: String.Encoding = encodingName.flatMap { encodingFromName($0) } ?? .utf8
        guard let htmlOrText = String(data: data, encoding: responseEncoding) else {
            throw EngineError.encodingFailed(encoding: encodingName ?? "utf-8")
        }

        // api=2 可选：从 HTML 内嵌脚本提取 JSON 片段（如 SPA 的 _obj.search={...}）
        if let pattern = listRule.scriptPattern, !pattern.isEmpty {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
                throw EngineError.invalidManifest(reason: "invalid scriptPattern: \(pattern)")
            }
            let range = NSRange(htmlOrText.startIndex..., in: htmlOrText)
            guard let match = regex.firstMatch(in: htmlOrText, options: [], range: range),
                  match.numberOfRanges > 1,
                  let r = Range(match.range(at: 1), in: htmlOrText),
                  let jsonData = String(htmlOrText[r]).data(using: .utf8) else {
                throw EngineError.parseNoItems(sourceId: sourceId, detail: "scriptPattern matched no JSON: \(pattern)")
            }
            return try parseJSON(
                jsonData,
                baseURL: baseURL,
                listRule: listRule,
                sourceId: sourceId,
                sourceName: sourceName,
                titlePrefix: titlePrefix,
                magnetResolve: magnetResolve
            )
        }

        switch listRule.type.lowercased() {
        case "html":
            return try parseHTML(
                htmlOrText,
                baseURL: baseURL,
                listRule: listRule,
                sourceId: sourceId,
                sourceName: sourceName,
                titlePrefix: titlePrefix,
                magnetResolve: magnetResolve
            )
        case "json":
            return try parseJSON(
                data,
                baseURL: baseURL,
                listRule: listRule,
                sourceId: sourceId,
                sourceName: sourceName,
                titlePrefix: titlePrefix,
                magnetResolve: magnetResolve
            )
        default:
            throw EngineError.invalidManifest(reason: "unsupported list.type \(listRule.type)")
        }
    }

    /// 解码响应文本（按声明编码，缺省 utf-8），供其他解析器复用
    static func decode(_ data: Data, encodingName: String?) throws -> String {
        let enc: String.Encoding = encodingName.flatMap { encodingFromName($0) } ?? .utf8
        guard let text = String(data: data, encoding: enc) else {
            throw EngineError.encodingFailed(encoding: encodingName ?? "utf-8")
        }
        return text
    }

    /// 对一组字段声明执行取值 + transforms，返回渲染后的字段值；供 HomeParser 复用
    static func renderFields(
        _ fields: [String: SourceRule.FieldConfig],
        rawValueAt: (String) -> Any?,
        baseURL: URL,
        sourceId: String
    ) -> [String: String?] {
        var values: [String: String?] = [:]
        for (field, config) in fields {
            let raw = rawValueAt(config.path ?? field)
            guard raw != nil else { values[field] = nil; continue }
            do {
                let rawString = stringValue(raw)
                let transforms = try DefaultTransformRegistry.shared.makeTransforms(from: config.transforms)
                let context = TransformContext(
                    sourceId: sourceId,
                    field: field,
                    baseURL: baseURL,
                    originalValue: rawString
                )
                let final = try TransformPipeline.run(
                    transforms: transforms,
                    initialValue: rawString,
                    context: context
                )
                values[field] = final
            } catch {
                values[field] = nil
            }
        }
        return values
    }

    // MARK: - HTML

    private static func parseHTML(
        _ html: String,
        baseURL: URL,
        listRule: SourceRule.ListConfig,
        sourceId: String,
        sourceName: String,
        titlePrefix: String?,
        magnetResolve: SourceRule.MagnetResolveConfig? = nil
    ) throws -> [TorrentItem] {
        let doc = try SwiftSoup.parse(html, baseURL.absoluteString)
        let elements = try doc.select(listRule.item)
        if elements.isEmpty() {
            throw EngineError.parseNoItems(
                sourceId: sourceId,
                detail: "list.item selector matched 0 nodes: \(listRule.item)"
            )
        }

        // 可选 href 整串正则过滤：排除同路径前缀的导航/分类链接
        let hrefRegex: NSRegularExpression? = listRule.itemHrefPattern.flatMap { pattern in
            guard !pattern.isEmpty else { return nil }
            return try? NSRegularExpression(pattern: pattern, options: [])
        }

        var items: [TorrentItem] = []
        for el in elements.array() {
            if let hrefRegex {
                let href = (try? el.attr("href")) ?? ""
                let nsHref = href as NSString
                guard let match = hrefRegex.firstMatch(in: href, options: [], range: NSRange(location: 0, length: nsHref.length)),
                      match.range.location == 0, match.range.length == nsHref.length else {
                    continue
                }
            }
            // 可选子节点存在性过滤：例如只保留含磁力 seed_id 跳转的资源行
            if let required = listRule.itemContainsSelector, !required.isEmpty {
                let missing = (try? el.select(required))?.isEmpty() ?? true
                if missing { continue }
            }
            if let item = try? buildItem(
                rawFields: { field, config in
                    try extractHTMLField(el, config: config)
                },
                listRule: listRule,
                baseURL: baseURL,
                sourceId: sourceId,
                sourceName: sourceName,
                titlePrefix: titlePrefix,
                magnetResolve: magnetResolve
            ) {
                items.append(item)
            }
        }
        return items
    }

    private static func extractHTMLField(_ el: Element, config: SourceRule.FieldConfig) throws -> String? {
        guard let selector = config.selector else { return nil }
        let target: Element
        if selector.isEmpty || selector == "." {
            target = el
        } else if let found = try el.select(selector).first() {
            target = found
        } else {
            return nil
        }
        let attr = (config.attr ?? "text").lowercased()
        if attr == "text" {
            return try target.text()
        }
        let value = try target.attr(attr)
        // title 属性缺失/为空时回退元素文本，避免仅因属性缺失而丢弃整条记录
        if attr == "title" && value.trimmingCharacters(in: .whitespaces).isEmpty {
            let text = try target.text()
            if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                return text
            }
        }
        return value
    }

    /// 对一组字段声明执行 HTML 元素取值（selector/attr）+ transforms；供 HomeParser 复用
    static func renderHTMLFields(
        _ fields: [String: SourceRule.FieldConfig],
        of el: Element,
        baseURL: URL,
        sourceId: String
    ) -> [String: String?] {
        var values: [String: String?] = [:]
        for (field, config) in fields {
            guard config.selector != nil else { values[field] = nil; continue }
            do {
                guard let raw = try extractHTMLField(el, config: config) else {
                    values[field] = nil
                    continue
                }
                let transforms = try DefaultTransformRegistry.shared.makeTransforms(from: config.transforms)
                let context = TransformContext(
                    sourceId: sourceId,
                    field: field,
                    baseURL: baseURL,
                    originalValue: raw
                )
                values[field] = try TransformPipeline.run(
                    transforms: transforms,
                    initialValue: raw,
                    context: context
                )
            } catch {
                values[field] = nil
            }
        }
        return values
    }

    // MARK: - JSON

    private static func parseJSON(
        _ data: Data,
        baseURL: URL,
        listRule: SourceRule.ListConfig,
        sourceId: String,
        sourceName: String,
        titlePrefix: String?,
        magnetResolve: SourceRule.MagnetResolveConfig? = nil
    ) throws -> [TorrentItem] {
        let json = try JSONSerialization.jsonObject(with: data)
        let target = value(at: listRule.item, in: json)
        // api=2 可选：列式对象（字段名 -> 并行数组）按索引 zip 成对象数组
        let array: [Any]
        if let dict = target as? [String: Any], let rows = columnarRows(dict) {
            array = rows
        } else if let direct = target as? [Any] {
            array = direct
        } else {
            throw EngineError.jsonPathNotFound(path: listRule.item, sourceId: sourceId)
        }
        if array.isEmpty {
            throw EngineError.parseNoItems(sourceId: sourceId, detail: "json array empty at \(listRule.item)")
        }

        var items: [TorrentItem] = []
        for element in array {
            if let item = try? buildItem(
                rawFields: { field, config in
                    guard let path = config.path else { return nil }
                    return stringValue(value(at: path, in: element))
                },
                listRule: listRule,
                baseURL: baseURL,
                sourceId: sourceId,
                sourceName: sourceName,
                titlePrefix: titlePrefix,
                magnetResolve: magnetResolve
            ) {
                items.append(item)
            }
        }
        return items
    }

    // MARK: - Build item

    private static func buildItem(
        rawFields: (String, SourceRule.FieldConfig) throws -> String?,
        listRule: SourceRule.ListConfig,
        baseURL: URL,
        sourceId: String,
        sourceName: String,
        titlePrefix: String?,
        magnetResolve: SourceRule.MagnetResolveConfig? = nil
    ) throws -> TorrentItem? {
        var values: [String: String?] = [:]

        for (field, config) in listRule.fields {
            let raw = try rawFields(field, config)
            let transforms = try DefaultTransformRegistry.shared.makeTransforms(from: config.transforms)
            let context = TransformContext(
                sourceId: sourceId,
                field: field,
                baseURL: baseURL,
                originalValue: raw
            )
            let final = try TransformPipeline.run(
                transforms: transforms,
                initialValue: raw,
                context: context
            )
            values[field] = final
        }

        let rawTitle = values["title"] ?? nil
        guard let rawTitle, !rawTitle.isEmpty else { return nil }
        let title: String
        if let prefix = titlePrefix?.trimmingCharacters(in: .whitespacesAndNewlines), !prefix.isEmpty {
            title = "\(prefix) · \(rawTitle)"
        } else {
            title = rawTitle
        }

        // api=2 可选：用本条记录的字段渲染详情请求地址
        if let template = listRule.detailUrlTemplate, !template.isEmpty {
            var rendered = template
            for (key, value) in values {
                if let v = value, !v.isEmpty {
                    rendered = rendered.replacingOccurrences(of: "{\(key)}", with: v)
                }
            }
            values["detailUrl"] = rendered
        }

        // api=2 可选：磁力中转页地址（urlField 取字段值，或 urlTemplate 用条目字段渲染）
        if let resolve = magnetResolve {
            if let field = resolve.urlField?.trimmingCharacters(in: .whitespacesAndNewlines),
               !field.isEmpty, let v = values[field] ?? nil, !v.isEmpty {
                values["resolveUrl"] = v
            } else if let template = resolve.urlTemplate?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !template.isEmpty {
                var rendered = template
                for (key, value) in values {
                    if let v = value, !v.isEmpty {
                        rendered = rendered.replacingOccurrences(of: "{\(key)}", with: v)
                    }
                }
                values["resolveUrl"] = rendered
            }
        }

        let seeders = values["seeders"].flatMap { Int($0 ?? "") }
        let leechers = values["leechers"].flatMap { Int($0 ?? "") }

        // 源站可选字段：language / quality（亦接受 resolution 作为清晰度别名）
        let language = values["language"].flatMap { $0 }
        let quality = values["quality"].flatMap { $0 } ?? values["resolution"].flatMap { $0 }

        return TorrentItem(
            title: title,
            size: values["size"].flatMap { $0 },
            seeders: seeders,
            leechers: leechers,
            magnet: values["magnet"].flatMap { $0 },
            detailUrl: values["detailUrl"].flatMap { $0 },
            sourceId: sourceId,
            sourceName: sourceName,
            language: language,
            quality: quality,
            resolveUrl: values["resolveUrl"].flatMap { $0 }
        )
    }

    /// 将列式对象 {"title": [...], "size": [...]} 按索引转换为对象数组
    static func columnarRows(_ dict: [String: Any]) -> [[String: Any]]? {
        let arrays = dict.compactMap { $0.value as? [Any] }
        guard !arrays.isEmpty else { return nil }
        let count = arrays.map(\.count).max() ?? 0
        guard count > 0 else { return nil }
        var rows: [[String: Any]] = []
        rows.reserveCapacity(count)
        for index in 0..<count {
            var row: [String: Any] = [:]
            for (key, value) in dict {
                if let arr = value as? [Any], index < arr.count {
                    row[key] = arr[index]
                } else {
                    row[key] = value
                }
            }
            rows.append(row)
        }
        return rows
    }

    // MARK: - JSON path (dot notation, simple)

    static func value(at path: String, in root: Any) -> Any? {
        if path.isEmpty { return root }
        let parts = path.split(separator: ".").map(String.init)
        var current: Any? = root
        for part in parts {
            guard let cur = current else { return nil }
            if let dict = cur as? [String: Any] {
                current = dict[part]
            } else if let arr = cur as? [Any], let idx = Int(part), idx >= 0, idx < arr.count {
                current = arr[idx]
            } else {
                return nil
            }
        }
        return current
    }

    static func stringValue(_ any: Any?) -> String? {
        guard let any else { return nil }
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        if any is NSNull { return nil }
        return String(describing: any)
    }

    static func encodingFromName(_ name: String) -> String.Encoding? {
        switch name.lowercased() {
        case "utf-8", "utf8": return .utf8
        case "gbk", "gb2312": return .init(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        default: return .utf8
        }
    }
}
