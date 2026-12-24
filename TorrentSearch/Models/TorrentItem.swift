import Foundation

/// 统一搜索结果模型
struct TorrentItem: Identifiable, Hashable, Codable {
    let id: String
    var title: String
    var size: String?
    var seeders: Int?
    var leechers: Int?
    var magnet: String?
    var detailUrl: String?
    var sourceId: String
    var sourceName: String
    /// 源站规则字段 `language`（或从标题推断）
    var language: String?
    /// 源站规则字段 `quality` / `resolution`（或从标题推断）
    var quality: String?
    /// magnetResolve 中转页地址（App 1.4.0+，不参与 id 去重）
    var resolveUrl: String?

    init(
        title: String,
        size: String? = nil,
        seeders: Int? = nil,
        leechers: Int? = nil,
        magnet: String? = nil,
        detailUrl: String? = nil,
        sourceId: String,
        sourceName: String,
        language: String? = nil,
        quality: String? = nil,
        resolveUrl: String? = nil
    ) {
        self.title = title
        self.size = size
        self.seeders = seeders
        self.leechers = leechers
        self.magnet = magnet
        self.detailUrl = detailUrl
        self.sourceId = sourceId
        self.sourceName = sourceName
        self.resolveUrl = resolveUrl

        let resolvedLanguage = Self.normalizeTag(language) ?? Self.inferLanguage(from: title)
        let resolvedQuality = Self.normalizeTag(quality) ?? Self.inferQuality(from: title)
        self.language = resolvedLanguage
        self.quality = resolvedQuality

        let key = [sourceId, magnet ?? "", detailUrl ?? "", title, size ?? ""].joined(separator: "|")
        self.id = key
    }

    var hasMagnet: Bool {
        guard let magnet, !magnet.isEmpty else { return false }
        return magnet.lowercased().hasPrefix("magnet:")
    }

    var metaLine: String {
        var parts: [String] = []
        if let size, !size.isEmpty { parts.append(size) }
        if let seeders, seeders > 0 { parts.append("↑\(seeders)") }
        if let leechers, leechers > 0 { parts.append("↓\(leechers)") }
        return parts.joined(separator: " · ")
    }

    /// 把体积字符串转成字节数，用于排序
    static func sizeBytes(_ text: String) -> Double {
        let units: [(String, Double)] = [
            ("TB", 1_099_511_627_776), ("GB", 1_073_741_824),
            ("MB", 1_048_576), ("KB", 1_024), ("B", 1)
        ]
        let upper = text.uppercased()
        for (unit, factor) in units {
            if let range = upper.range(of: unit) {
                let numberPart = upper[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
                if let value = Double(numberPart) {
                    return value * factor
                }
            }
        }
        return Double(upper.trimmingCharacters(in: CharacterSet.decimalDigits.inverted)) ?? 0
    }

    static func normalizeTag(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    /// 标题推断清晰度（源站未提供 quality 字段时）
    static func inferQuality(from title: String) -> String? {
        let t = title.uppercased()
        let patterns: [(String, String)] = [
            ("2160P", "2160p"), ("4K", "4K"), ("UHD", "4K"),
            ("1080P", "1080p"), ("720P", "720p"), ("480P", "480p"),
            ("REPACK", "REPACK"), ("REMUX", "REMUX"),
            ("BLURAY", "BluRay"), ("BLU-RAY", "BluRay"), ("BDRIP", "BDRip"),
            ("WEB-DL", "WEB-DL"), ("WEBDL", "WEB-DL"), ("WEBRIP", "WEBRip"),
            ("HDRIP", "HDRip"), ("HDTV", "HDTV")
        ]
        for (needle, label) in patterns {
            if t.contains(needle) { return label }
        }
        return nil
    }

    /// 标题推断语言/字幕（源站未提供 language 字段时）
    static func inferLanguage(from title: String) -> String? {
        let patterns: [(String, String)] = [
            ("国语", "国语"), ("粤语", "粤语"), ("双语", "双语"),
            ("简中", "简中"), ("繁中", "繁中"), ("中字", "中字"),
            ("中英", "中英"), ("无字幕", "无字幕"),
            ("日语", "日语"), ("韩语", "韩语"), ("英语", "英语"),
            ("CHI", "中文"), ("CHT", "繁中"), ("CHS", "简中"),
            ("ENG", "英语"), ("JAP", "日语"), ("KOR", "韩语")
        ]
        for (needle, label) in patterns {
            if needle.count <= 3 {
                // 短英文码用边界匹配，避免 LENGTH 误命中 ENG 等
                if containsToken(title, needle) { return label }
            } else if title.contains(needle) {
                return label
            }
        }
        return nil
    }

    /// 大小写不敏感、非字母数字边界的子串匹配（用于 ENG/CHI 等短标签）
    private static func containsToken(_ text: String, _ token: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: token)
        let pattern = "(?<![A-Za-z0-9])" + escaped + "(?![A-Za-z0-9])"
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
