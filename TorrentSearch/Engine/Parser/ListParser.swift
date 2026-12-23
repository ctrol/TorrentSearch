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
        let responseEncoding: String.Encoding = encodingName.flatMap { encodingFromName($0) } ?? .utf8
        guard let htmlOrText = String(data: data, encoding: responseEncoding) else {
            throw EngineError.encodingFailed(encoding: encodingName ?? "utf-8")
        }

        switch rule.list.type.lowercased() {
        case "html":
            return try parseHTML(
                htmlOrText,
                baseURL: baseURL,
                rule: rule,
                sourceId: sourceId,
                sourceName: sourceName
            )
        case "json":
            return try parseJSON(
                data,
                baseURL: baseURL,
                rule: rule,
                sourceId: sourceId,
                sourceName: sourceName
            )
        default:
            throw EngineError.invalidManifest(reason: "unsupported list.type \(rule.list.type)")
        }
    }

    // MARK: - HTML

    private static func parseHTML(
        _ html: String,
        baseURL: URL,
        rule: SourceRule,
        sourceId: String,
        sourceName: String
    ) throws -> [TorrentItem] {
        let doc = try SwiftSoup.parse(html, baseURL.absoluteString)
        let elements = try doc.select(rule.list.item)
        if elements.isEmpty() {
            throw EngineError.parseNoItems(
                sourceId: sourceId,
                detail: "list.item selector matched 0 nodes: \(rule.list.item)"
            )
        }

        var items: [TorrentItem] = []
        for el in elements.array() {
            if let item = try? buildItem(
                rawFields: { field, config in
                    try extractHTMLField(el, config: config)
                },
                rule: rule,
                baseURL: baseURL,
                sourceId: sourceId,
                sourceName: sourceName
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
        return try target.attr(attr)
    }

    // MARK: - JSON

    private static func parseJSON(
        _ data: Data,
        baseURL: URL,
        rule: SourceRule,
        sourceId: String,
        sourceName: String
    ) throws -> [TorrentItem] {
        let json = try JSONSerialization.jsonObject(with: data)
        guard let array = value(at: rule.list.item, in: json) as? [Any] else {
            throw EngineError.jsonPathNotFound(path: rule.list.item, sourceId: sourceId)
        }
        if array.isEmpty {
            throw EngineError.parseNoItems(sourceId: sourceId, detail: "json array empty at \(rule.list.item)")
        }

        var items: [TorrentItem] = []
        for element in array {
            if let item = try? buildItem(
                rawFields: { field, config in
                    guard let path = config.path else { return nil }
                    return stringValue(value(at: path, in: element))
                },
                rule: rule,
                baseURL: baseURL,
                sourceId: sourceId,
                sourceName: sourceName
            ) {
                items.append(item)
            }
        }
        return items
    }

    // MARK: - Build item

    private static func buildItem(
        rawFields: (String, SourceRule.FieldConfig) throws -> String?,
        rule: SourceRule,
        baseURL: URL,
        sourceId: String,
        sourceName: String
    ) throws -> TorrentItem? {
        var values: [String: String?] = [:]

        for (field, config) in rule.list.fields {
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

        let title = values["title"] ?? nil
        guard let title, !title.isEmpty else { return nil }

        let seeders = values["seeders"].flatMap { Int($0 ?? "") }
        let leechers = values["leechers"].flatMap { Int($0 ?? "") }

        return TorrentItem(
            title: title,
            size: values["size"] ?? nil,
            seeders: seeders,
            leechers: leechers,
            magnet: values["magnet"] ?? nil,
            detailUrl: values["detailUrl"] ?? nil,
            sourceId: sourceId,
            sourceName: sourceName
        )
    }

    // MARK: - JSON path (dot notation, simple)

    private static func value(at path: String, in root: Any) -> Any? {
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

    private static func stringValue(_ any: Any?) -> String? {
        guard let any else { return nil }
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        if any is NSNull { return nil }
        return String(describing: any)
    }

    private static func encodingFromName(_ name: String) -> String.Encoding? {
        switch name.lowercased() {
        case "utf-8", "utf8": return .utf8
        case "gbk", "gb2312": return .init(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        default: return .utf8
        }
    }
}
