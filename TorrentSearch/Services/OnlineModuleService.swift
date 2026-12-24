import Foundation
import CryptoKit

/// 在线模块库清单条目（Module/index.json）
struct OnlineModuleEntry: Codable, Identifiable {
    let id: String
    let name: String
    let version: String
    let api: Int
    let description: String?
    let minAppVersion: String?
    /// ZIP 文件名，位于清单同级目录
    let file: String
    /// 可选：ZIP 的 SHA-256，用于完整性校验
    let sha256: String?

    var zipName: String { file.hasSuffix(".zip") ? file : file + ".zip" }
}

struct OnlineModuleIndex: Codable {
    let updated: String?
    let modules: [OnlineModuleEntry]
}

/// 在线模块服务：拉取清单、下载 ZIP（多镜像回落）
enum OnlineModuleService {
    static let indexPaths = [
        "https://raw.githubusercontent.com/ctrol/TorrentSearchModule/main/Module/index.json",
        "https://cdn.jsdelivr.net/gh/ctrol/TorrentSearchModule@main/Module/index.json"
    ]
    static let fileBasePaths = [
        "https://raw.githubusercontent.com/ctrol/TorrentSearchModule/main/Module/",
        "https://cdn.jsdelivr.net/gh/ctrol/TorrentSearchModule@main/Module/"
    ]

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 60
        return URLSession(configuration: config)
    }()

    static func fetchIndex() async throws -> OnlineModuleIndex {
        var lastError: Error = EngineError.networkUnavailable
        for urlString in indexPaths {
            guard let url = URL(string: urlString) else { continue }
            do {
                let (data, response) = try await session.data(from: url)
                guard let http = response as? HTTPURLResponse else {
                    throw EngineError.networkUnavailable
                }
                guard http.statusCode == 200 else {
                    throw EngineError.httpStatus(code: http.statusCode, url: urlString)
                }
                let decoder = JSONDecoder()
                do {
                    return try decoder.decode(OnlineModuleIndex.self, from: data)
                } catch {
                    // 兼容裸数组格式的清单
                    let entries = try decoder.decode([OnlineModuleEntry].self, from: data)
                    return OnlineModuleIndex(updated: nil, modules: entries)
                }
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    /// 下载模块 ZIP 到临时文件，返回本地地址；sha256 存在时校验完整性
    static func downloadZIP(of entry: OnlineModuleEntry) async throws -> URL {
        var lastError: Error = EngineError.networkUnavailable
        for base in fileBasePaths {
            guard let url = URL(string: base + entry.zipName) else { continue }
            do {
                let (data, response) = try await session.data(from: url)
                guard let http = response as? HTTPURLResponse else {
                    throw EngineError.networkUnavailable
                }
                guard http.statusCode == 200 else {
                    throw EngineError.httpStatus(code: http.statusCode, url: url.absoluteString)
                }
                // ZIP 魔数校验，防止镜像返回 HTML 错误页
                guard data.count > 4, data.prefix(4) == Data([0x50, 0x4B, 0x03, 0x04]) else {
                    throw EngineError.zipInvalid(reason: "下载内容不是有效的 ZIP 模块")
                }
                if let expected = entry.sha256?.lowercased(), !expected.isEmpty {
                    let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                    guard digest == expected else {
                        throw EngineError.zipInvalid(reason: "文件校验值不匹配，可能已损坏或被篡改")
                    }
                }
                let target = FileManager.default.temporaryDirectory
                    .appendingPathComponent("online-\(entry.id)-\(entry.zipName)")
                try data.write(to: target, options: .atomic)
                return target
            } catch {
                lastError = error
            }
        }
        throw lastError
    }
}
