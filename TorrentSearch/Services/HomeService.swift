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
        // 网络类错误最多重试 2 次（指数退避），缓解偶发的 TLS/连接抖动
        let maxAttempts = 3
        var lastError: Error?
        for attempt in 1...maxAttempts {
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
                let groups = try await HomeParser.parse(
                    data: response.data,
                    rule: rule,
                    siteURL: response.url,
                    sourceId: source.manifest.id,
                    sourceName: source.manifest.name,
                    detailFetcher: { detailURL in
                        // 详情页与首页同会话（api=2 走握手 Cookie，api=1 走共享客户端）
                        let resp: SourceHTTPClient.Response?
                        if rule.api >= 2 {
                            resp = try? await AuthHandshake.shared.request(
                                method: "GET",
                                urlString: detailURL.absoluteString,
                                headers: rule.search.headers,
                                body: nil,
                                contentType: nil,
                                rule: rule,
                                source: source
                            )
                        } else {
                            resp = try? await SourceHTTPClient.shared.get(
                                urlString: detailURL.absoluteString,
                                headers: rule.search.headers,
                                allowedHosts: source.manifest.hosts,
                                sourceId: source.manifest.id
                            )
                        }
                        guard let data = resp?.data else { return nil }
                        return String(data: data, encoding: .utf8)
                            ?? String(data: data, encoding: .isoLatin1)
                    }
                )
                if groups.isEmpty {
                    // 站点可达但没解析出栏目：视为失败，可重试（可能是握手页/限流页）
                    throw EngineError.parseNoItems(
                        sourceId: source.manifest.id,
                        detail: "首页未解析出栏目"
                    )
                }
                return HomeFetchOutcome(groups: groups, failureMessage: nil)
            } catch {
                lastError = error
                // 任务已被取消（用户切换页面等）：立即停止重试，由调用方丢弃结果
                if Task.isCancelled { break }
                if attempt < maxAttempts {
                    try? await Task.sleep(nanoseconds: UInt64(attempt) * 800_000_000)
                }
            }
        }
        return HomeFetchOutcome(groups: [], failureMessage: Self.friendlyMessage(lastError))
    }

    /// 把底层错误映射成用户可读的诊断文案
    private static func friendlyMessage(_ error: Error?) -> String {
        guard let error else { return "未知错误" }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .secureConnectionFailed:
                return "安全连接失败（HTTPS 握手失败，站点或网络异常）"
            case .serverCertificateUntrusted:
                return "服务器证书不受信任"
            case .timedOut:
                return "连接超时"
            case .cannotConnectToHost, .cannotFindHost:
                return "无法连接服务器（域名或网络异常）"
            case .networkConnectionLost:
                return "网络连接中断"
            case .cancelled:
                return "请求已取消"
            case .notConnectedToInternet:
                return "设备未联网"
            default:
                return urlError.localizedDescription
            }
        }
        return error.localizedDescription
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
