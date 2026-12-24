import Foundation
import ZIPFoundation

/// App 支持的最高规则 api
enum AppConstants {
    static let maxSupportedAPI = 2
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
        let ruleData: Data
        do {
            ruleData = try Data(contentsOf: ruleURL)
        } catch {
            throw EngineError.invalidManifest(reason: "无法读取规则文件 \(manifest.ruleFile)")
        }
        do {
            let rule = try JSONDecoder().decode(SourceRule.self, from: ruleData)
            try validateRule(rule, manifest: manifest)
        } catch let error as EngineError {
            throw error
        } catch {
            throw EngineError.invalidManifest(reason: "规则文件无效：\(error.localizedDescription)")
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

    private func validateRule(_ rule: SourceRule, manifest: SourceManifest) throws {
        guard rule.api >= 1 && rule.api <= AppConstants.maxSupportedAPI else {
            throw EngineError.unsupportedAPI(moduleAPI: rule.api, appAPI: AppConstants.maxSupportedAPI)
        }
        if let method = rule.search.method?.uppercased(), method != "GET" && method != "POST" {
            throw EngineError.authInvalid(reason: "不支持的请求方法：\(method)")
        }

        guard rule.api <= 1 else {
            try validateAPITwoFields(rule, manifest: manifest)
            try validateHome(rule)
            return
        }
        // api=1 模块不应声明握手字段
        guard rule.auth == nil && rule.login == nil else {
            throw EngineError.authInvalid(reason: "握手与登录字段需要 api=2")
        }
        try validateHome(rule)
    }

    /// home 首页推荐配置校验（api=1/2 均可用）
    private func validateHome(_ rule: SourceRule) throws {
        if let home = rule.home, home.enabled != false {
            guard !home.sections.isEmpty else {
                throw EngineError.invalidManifest(reason: "home.enabled 时必须提供至少一个 home.sections 条目")
            }
            guard (1...12).contains(home.sections.count) else {
                throw EngineError.invalidManifest(reason: "home.sections 数量需在 1...12 之间")
            }
            for section in home.sections {
                let type = section.type.lowercased()
                guard type == "json" || type == "html" else {
                    throw EngineError.invalidManifest(reason: "home.sections.type 支持 json 或 html（App 1.1.7+）")
                }
                let staticTitle = section.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if type == "html" {
                    // html 栏目：item 为条目 CSS 选择器，title 用静态标题
                    guard !staticTitle.isEmpty else {
                        throw EngineError.invalidManifest(reason: "home.sections(type=html) 需要 title")
                    }
                    guard let itemSelector = section.item?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !itemSelector.isEmpty else {
                        throw EngineError.invalidManifest(reason: "home.sections(type=html) 需要 item 选择器")
                    }
                    guard let titleField = section.fields["title"], titleField.selector != nil else {
                        throw EngineError.invalidManifest(reason: "home.sections(type=html) 的 title 字段需要 selector")
                    }
                } else {
                    guard !staticTitle.isEmpty || !(section.titlePath ?? "").isEmpty else {
                        throw EngineError.invalidManifest(reason: "home.sections 需要 title 或 titlePath")
                    }
                }
                guard section.fields["title"] != nil else {
                    throw EngineError.invalidManifest(reason: "home.sections.fields 必须包含 title")
                }
                for template in [section.posterTemplate, section.detailUrlTemplate] {
                    guard let template, !template.isEmpty else { continue }
                    guard template.lowercased().hasPrefix("https://") else {
                        throw EngineError.invalidManifest(reason: "home 模板地址必须为 https：\(template)")
                    }
                }
                if let posterDetail = section.posterDetail {
                    guard !posterDetail.selector.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw EngineError.invalidManifest(reason: "home.sections.posterDetail 需要 selector")
                    }
                }
            }
        }
    }

    private func validateAPITwoFields(_ rule: SourceRule, manifest: SourceManifest) throws {
        if let auth = rule.auth {
            guard auth.type == "pow-rsw" else {
                throw EngineError.authUnsupported(type: auth.type)
            }
            let challengePath = auth.challengeUrl ?? "/res/pow"
            let submitPath = auth.submitUrl ?? challengePath
            _ = try AuthURLResolver.resolve(challengePath, base: rule.search.url, allowedHosts: manifest.hosts)
            _ = try AuthURLResolver.resolve(submitPath, base: rule.search.url, allowedHosts: manifest.hosts)
            if let challengeMethod = auth.challengeMethod?.uppercased(), challengeMethod != "GET" {
                throw EngineError.authInvalid(reason: "挑战请求仅支持 GET")
            }
            if let submitMethod = auth.submitMethod?.uppercased(), submitMethod != "POST" {
                throw EngineError.authInvalid(reason: "提交请求仅支持 POST")
            }
            if let maxSteps = auth.maxSteps, maxSteps < 1 || maxSteps > 1_000_000 {
                throw EngineError.authInvalid(reason: "maxSteps 需在 1...1000000 之间")
            }
            if let maxAttempts = auth.maxAttempts, maxAttempts < 1 || maxAttempts > 5 {
                throw EngineError.authInvalid(reason: "maxAttempts 需在 1...5 之间")
            }
        }
        if let login = rule.login, login.required == true {
            guard let loginURL = login.url else {
                throw EngineError.authInvalid(reason: "login.required=true 时必须提供 login.url")
            }
            _ = try AuthURLResolver.resolve(loginURL, base: rule.search.url, allowedHosts: manifest.hosts)
        }
        if let resolve = rule.detail?.magnetResolve {
            let hasTemplate = !(resolve.urlTemplate ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasField = !(resolve.urlField ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            guard hasTemplate || hasField else {
                throw EngineError.authInvalid(reason: "magnetResolve 需要 urlTemplate 或 urlField 之一")
            }
            if let pattern = resolve.pattern, !pattern.isEmpty {
                do {
                    _ = try NSRegularExpression(pattern: pattern, options: [])
                } catch {
                    throw EngineError.authInvalid(reason: "magnetResolve.pattern 正则无效：\(pattern)")
                }
            }
            if let encoding = resolve.encoding?.lowercased(),
               encoding != "base64" && encoding != "plain" {
                throw EngineError.authInvalid(reason: "magnetResolve.encoding 仅支持 base64 或 plain")
            }
            if let maxItems = resolve.maxItems, maxItems < 1 || maxItems > 50 {
                throw EngineError.authInvalid(reason: "magnetResolve.maxItems 需在 1...50 之间")
            }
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
