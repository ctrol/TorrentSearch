import Foundation

/// 首页推荐服务：并发拉取各启用源的推荐栏目，失败源静默降级
actor HomeService {
    static let shared = HomeService()

    private let handshake = AuthHandshake.shared
    private let client = SourceHTTPClient.shared

    struct HomeFetchResult {
        let groups: [HomeSectionGroup]
        /// 源名称 -> 诊断信息（仅展示，不阻断）
        let diagnostics: [String]
    }

    func fetchHome(
        sources: [InstalledSource],
        rules: [String: SourceRule]
    ) async -> HomeFetchResult {
        var diagnostics: [String] = []
        let collected = await withTaskGroup(
            of: (String, HomeFetchOutcome).self
        ) { group in
            for source in sources {
                guard let rule = rules[source.manifest.id],
                      let home = rule.home,
                      home.enabled != false,
                      !home.sections.isEmpty else { continue }
                group.addTask {
                    let outcome = await self.fetchOne(source: source, rule: rule)
                    return (source.manifest.name, outcome)
                }
            }
            var groups: [HomeSectionGroup] = []
            var failures: [String] = []
            for await (name, outcome) in group {
                groups.append(contentsOf: outcome.groups)
                if let failure = outcome.failureMessage {
                    failures.append("\(name)：\(failure)")
                }
            }
            diagnostics = failures
            return groups
        }
        return HomeFetchResult(groups: collected, diagnostics: diagnostics)
    }

    /// 单个源的抓取结果：成功带栏目，失败带诊断文案
    private struct HomeFetchOutcome {
        let groups: [HomeSectionGroup]
        let failureMessage: String?
    }

    private func fetchOne(
        source: InstalledSource,
        rule: SourceRule
    ) async -> HomeFetchOutcome {
        guard let home = rule.home else { return HomeFetchOutcome(groups: [], failureMessage: nil) }
        do {
            let urlString = try homeURL(for: home, rule: rule, source: source)
            let response: SourceHTTPClient.Response
            if rule.api >= 2 {
                response = try await handshake.request(
                    method: "GET",
                    urlString: urlString,
                    headers: rule.search.headers,
                    body: nil,
                    contentType: nil,
                    rule: rule,
                    source: source
                )
            } else {
                response = try await client.get(
                    urlString: urlString,
                    headers: rule.search.headers,
                    allowedHosts: source.manifest.hosts,
                    sourceId: source.manifest.id
                )
            }
            let groups = try HomeParser.parse(
                data: response.data,
                rule: rule,
                siteURL: response.url,
                sourceId: source.manifest.id,
                sourceName: source.manifest.name
            )
            return HomeFetchOutcome(groups: groups, failureMessage: nil)
        } catch {
            return HomeFetchOutcome(groups: [], failureMessage: error.localizedDescription)
        }
    }

    /// 解析首页地址：绝对 URL 或相对 search.url 站点的路径，必须 HTTPS 且在 hosts 白名单内
    private func homeURL(for home: SourceRule.HomeConfig, rule: SourceRule, source: InstalledSource) throws -> String {
        let raw = home.url?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if raw.isEmpty {
            // 缺省站点根路径
            return try AuthURLResolver.resolve("/", base: rule.search.url, allowedHosts: source.manifest.hosts)
        }
        if raw.lowercased().hasPrefix("https://") {
            _ = try AuthURLResolver.parseAbsolute(raw, allowedHosts: source.manifest.hosts)
            return raw
        }
        return try AuthURLResolver.resolve(raw, base: rule.search.url, allowedHosts: source.manifest.hosts)
    }
}
