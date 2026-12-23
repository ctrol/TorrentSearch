import Foundation
import ZIPFoundation

/// App 支持的最高规则 api
enum AppConstants {
    static let maxSupportedAPI = 1
    static let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    static let sourcesDirectoryName = "Sources"
}

/// 负责 ZIP 解压、校验、写入沙盒
final class SourceModuleLoader {
    private let fileManager = FileManager.default

    private var sourcesRoot: URL {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent(AppConstants.sourcesDirectoryName, isDirectory: true)
    }

    func ensureSourcesRoot() throws {
        if !fileManager.fileExists(atPath: sourcesRoot.path) {
            try fileManager.createDirectory(at: sourcesRoot, withIntermediateDirectories: true)
        }
    }

    /// 从 ZIP 文件导入，返回清单与安装目录名
    func importZIP(from zipURL: URL) throws -> (manifest: SourceManifest, directoryName: String) {
        try ensureSourcesRoot()

        // 先校验 ZIP 文件头，避免误选其他文件产生晦涩的解压错误
        do {
            let handle = try FileHandle(forReadingFrom: zipURL)
            defer { try? handle.close() }
            let header = try handle.read(upToCount: 4)
            let valid = header == Data([0x50, 0x4B, 0x03, 0x04])   // PK\x03\x04
                || header == Data([0x50, 0x4B, 0x05, 0x06])       // 空 ZIP
            guard valid else {
                throw EngineError.zipInvalid(reason: "所选文件不是有效的 ZIP 包：\(zipURL.lastPathComponent)")
            }
        } catch let error as EngineError {
            throw error
        } catch {
            throw EngineError.zipInvalid(reason: error.localizedDescription)
        }

        let tempDir = fileManager.temporaryDirectory
            .appendingPathComponent("src-import-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: tempDir) }

        try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)

        do {
            try fileManager.unzipItem(at: zipURL, to: tempDir)
        } catch {
            throw EngineError.zipInvalid(reason: error.localizedDescription)
        }

        // 支持 zip 根目录直接是文件，或单层包装目录
        let contentRoot = try resolveContentRoot(tempDir)

        let manifestURL = contentRoot.appendingPathComponent("manifest.json")
        guard fileManager.fileExists(atPath: manifestURL.path) else {
            throw EngineError.missingManifest
        }

        let manifestData: Data
        do {
            manifestData = try Data(contentsOf: manifestURL)
        } catch {
            throw EngineError.invalidManifest(reason: "无法读取 manifest.json")
        }

        let manifest: SourceManifest
        do {
            manifest = try JSONDecoder().decode(SourceManifest.self, from: manifestData)
        } catch {
            throw EngineError.invalidManifest(reason: error.localizedDescription)
        }

        try validate(manifest: manifest)

        let ruleURL = contentRoot.appendingPathComponent(manifest.ruleFile)
        guard fileManager.fileExists(atPath: ruleURL.path) else {
            throw EngineError.missingRuleFile(path: manifest.ruleFile)
        }

        // 覆盖安装
        let dest = sourcesRoot.appendingPathComponent(manifest.id, isDirectory: true)
        if fileManager.fileExists(atPath: dest.path) {
            try fileManager.removeItem(at: dest)
        }
        try fileManager.copyItem(at: contentRoot, to: dest)

        return (manifest, manifest.id)
    }

    func loadRule(for source: InstalledSource) throws -> SourceRule {
        let dir = sourcesRoot.appendingPathComponent(source.directoryName, isDirectory: true)
        let ruleURL = dir.appendingPathComponent(source.manifest.ruleFile)
        guard fileManager.fileExists(atPath: ruleURL.path) else {
            throw EngineError.missingRuleFile(path: source.manifest.ruleFile)
        }
        let data = try Data(contentsOf: ruleURL)
        return try JSONDecoder().decode(SourceRule.self, from: data)
    }

    func moduleDirectory(for id: String) -> URL {
        sourcesRoot.appendingPathComponent(id, isDirectory: true)
    }

    func removeModuleDirectory(id: String) throws {
        let dir = moduleDirectory(for: id)
        if fileManager.fileExists(atPath: dir.path) {
            try fileManager.removeItem(at: dir)
        }
    }

    // MARK: - Private

    private func resolveContentRoot(_ tempDir: URL) throws -> URL {
        let contents = try fileManager.contentsOfDirectory(
            at: tempDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        if contents.contains(where: { $0.lastPathComponent == "manifest.json" }) {
            return tempDir
        }
        let dirs = contents.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        if dirs.count == 1 {
            let nested = dirs[0]
            if fileManager.fileExists(atPath: nested.appendingPathComponent("manifest.json").path) {
                return nested
            }
        }
        throw EngineError.missingManifest
    }

    private func validate(manifest: SourceManifest) throws {
        guard SourceManifest.isValidId(manifest.id) else {
            throw EngineError.invalidModuleId(manifest.id)
        }
        guard !manifest.hosts.isEmpty else {
            throw EngineError.invalidManifest(reason: "hosts 不能为空")
        }
        guard manifest.api <= AppConstants.maxSupportedAPI else {
            throw EngineError.unsupportedAPI(
                moduleAPI: manifest.api,
                appAPI: AppConstants.maxSupportedAPI
            )
        }
        if let min = manifest.minAppVersion,
           compareVersion(AppConstants.appVersion, lessThan: min) {
            throw EngineError.appVersionTooLow(
                required: min,
                current: AppConstants.appVersion
            )
        }
    }

    /// 简单语义化比较：a < b
    private func compareVersion(_ a: String, lessThan b: String) -> Bool {
        let pa = a.split(separator: ".").compactMap { Int($0) }
        let pb = b.split(separator: ".").compactMap { Int($0) }
        let count = max(pa.count, pb.count)
        for i in 0..<count {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x < y { return true }
            if x > y { return false }
        }
        return false
    }
}
