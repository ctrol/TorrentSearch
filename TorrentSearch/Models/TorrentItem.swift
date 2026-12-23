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
        if let seeders { parts.append("↑\(seeders)") }
        if let leechers { parts.append("↓\(leechers)") }
        return parts.joined(separator: " · ")
    }
}
