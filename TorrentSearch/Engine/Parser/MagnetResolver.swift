import Foundation

/// 磁力中转页解析（api=2 `detail.magnetResolve`）：
/// 抓取条目声明的中转页地址，按正则提取磁力（缺省支持 `const data="base64"` 与明文 magnet:）。
enum MagnetResolver {
    /// 默认提取：优先内嵌脚本 base64（`const data="..."`），失败再回退明文 magnet:
    private static let defaultBase64Pattern = "(?:const|var)\\s+data\\s*=\\s*[\"']([A-Za-z0-9+/=]+)[\"']"
    private static let plainMagnetPattern = "magnet:\\?[^\\s\"'<>\\\\]+"

    static func extractMagnet(from text: String, config: SourceRule.MagnetResolveConfig) -> String? {
        let encoding = (config.encoding ?? "base64").lowercased()
        if let pattern = config.pattern, !pattern.isEmpty {
            guard let raw = firstCaptureGroup(in: text, pattern: pattern) else { return nil }
            return normalize(encoding == "plain" ? raw : base64Decode(raw))
        }
        if let encoded = firstCaptureGroup(in: text, pattern: defaultBase64Pattern) {
            if let magnet = normalize(base64Decode(encoded)) { return magnet }
        }
        if let direct = firstCaptureGroup(in: text, pattern: plainMagnetPattern) {
            return normalize(direct)
        }
        return nil
    }

    // MARK: - Private

    private static func firstCaptureGroup(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges > 1,
              let group = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[group])
    }

    /// 容错 base64 解码：自动补齐 padding、忽略空白
    private static func base64Decode(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        value += String(repeating: "=", count: (4 - value.count % 4) % 4)
        guard let data = Data(base64Encoded: value, options: [.ignoreUnknownCharacters]) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// 规范化：去空白，必须以 magnet: 开头
    private static func normalize(_ value: String?) -> String? {
        guard var magnet = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !magnet.isEmpty else { return nil }
        magnet = magnet.replacingOccurrences(of: "&amp;", with: "&")
        guard magnet.lowercased().hasPrefix("magnet:") else { return nil }
        return magnet
    }
}

/// 中转页解析结果内存缓存：同一 seed 的磁力不会变化，7 天过期，容量上限防止膨胀
actor MagnetResolveCache {
    static let shared = MagnetResolveCache()

    private struct Entry {
        let magnet: String
        let at: Date
    }

    private var storage: [String: Entry] = [:]
    private var order: [String] = []
    private let ttl: TimeInterval = 7 * 24 * 3600
    private let capacity = 4096

    func get(_ url: String) -> String? {
        guard let entry = storage[url] else { return nil }
        guard Date().timeIntervalSince(entry.at) < ttl else {
            storage.removeValue(forKey: url)
            order.removeAll { $0 == url }
            return nil
        }
        return entry.magnet
    }

    func set(_ url: String, magnet: String) {
        if storage[url] == nil {
            order.append(url)
        }
        storage[url] = Entry(magnet: magnet, at: Date())
        while order.count > capacity {
            let evicted = order.removeFirst()
            storage.removeValue(forKey: evicted)
        }
    }
}
