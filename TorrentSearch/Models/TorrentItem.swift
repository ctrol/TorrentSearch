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

    init(
        title: String,
        size: String? = nil,
        seeders: Int? = nil,
        leechers: Int? = nil,
        magnet: String? = nil,
        detailUrl: String? = nil,
        sourceId: String,
        sourceName: String
    ) {
        self.title = title
        self.size = size
        self.seeders = seeders
        self.leechers = leechers
        self.magnet = magnet
        self.detailUrl = detailUrl
        self.sourceId = sourceId
        self.sourceName = sourceName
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

    /// 把 "52.81GB" / "3GB" / "700MB" / "1.2TB" 之类的体积字符串转成字节数，用于排序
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
        // 纯数字时按字节处理
        return Double(upper.trimmingCharacters(in: CharacterSet.decimalDigits.inverted)) ?? 0
    }
}
