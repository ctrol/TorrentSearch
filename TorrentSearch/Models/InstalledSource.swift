import Foundation

/// 本地已安装的站源记录
struct InstalledSource: Identifiable, Codable, Equatable, Hashable {
    var id: String { manifest.id }

    var manifest: SourceManifest
    var enabled: Bool
    /// 解压后目录名（Documents/Sources/{id}）
    var directoryName: String
    var installedAt: Date
    var updatedAt: Date
    /// App 内置站源，随 App 分发，不可删除
    var isBuiltin: Bool = false

    var displayName: String { manifest.name }
    var version: String { manifest.version }
    var api: Int { manifest.api }
}
