import Foundation

/// 模块清单（manifest.json）
struct SourceManifest: Codable, Equatable, Hashable {
    let api: Int
    let id: String
    let name: String
    let version: String
    let author: String?
    let description: String?
    let hosts: [String]
    let minAppVersion: String?
    let ruleFile: String

    /// id 合法性：小写字母、数字、连字符，1...32
    static func isValidId(_ id: String) -> Bool {
        let pattern = #"^[a-z0-9-]{1,32}$"#
        return id.range(of: pattern, options: .regularExpression) != nil
    }
}
