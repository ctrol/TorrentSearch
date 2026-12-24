import Foundation

/// 网络客户端：HTTPS 强制 + hosts 白名单 + api=2 会话 Cookie
actor SourceHTTPClient {
    static let shared = SourceHTTPClient()

    /// api=1 老路径：保持原有 ephemeral 会话行为，不引入 Cookie 会话改动
    private let legacySession: URLSession
    /// api=2 路径：禁用 URLSession 自动 Cookie，由 SourceSessionStore 按源隔离管理
    private let session: URLSession
    private let sessions = SourceSessionStore.shared

    private init() {
        let legacyConfig = URLSessionConfiguration.ephemeral
        legacyConfig.timeoutIntervalForRequest = 30
        legacyConfig.timeoutIntervalForResource = 60
        legacyConfig.httpAdditionalHeaders = ["Accept": "text/html,application/json,*/*"]
        legacySession = URLSession(configuration: legacyConfig)

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        config.httpAdditionalHeaders = ["Accept": "text/html,application/json,*/*"]
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        session = URLSession(configuration: config)
    }

    struct Response {
        let data: Data
        let url: URL
        let statusCode: Int
        let headers: [String: String]
    }

    /// api=1 兼容入口：仅 GET，行为与旧版一致
    func get(
        urlString: String,
        headers: [String: String]?,
        allowedHosts: [String],
        sourceId: String
    ) async throws -> Response {
        try await perform(
            method: "GET",
            urlString: urlString,
            headers: headers,
            body: nil,
            contentType: nil,
            allowedHosts: allowedHosts,
            sourceId: sourceId,
            useSession: false
        )
    }

    /// api=2 会话入口：支持 GET/POST 与按源隔离的 Cookie
    func sessionRequest(
        method: String,
        urlString: String,
        headers: [String: String]?,
        body: String?,
        contentType: String?,
        allowedHosts: [String],
        sourceId: String
    ) async throws -> Response {
        let upper = method.uppercased()
        guard upper == "GET" || upper == "POST" else {
            throw EngineError.authInvalid(reason: "不支持的请求方法：\(method)")
        }
        return try await perform(
            method: upper,
            urlString: urlString,
            headers: headers,
            body: body,
            contentType: contentType,
            allowedHosts: allowedHosts,
            sourceId: sourceId,
            useSession: true
        )
    }

    // MARK: - Private

    private func perform(
        method: String,
        urlString: String,
        headers: [String: String]?,
        body: String?,
        contentType: String?,
        allowedHosts: [String],
        sourceId: String,
        useSession: Bool
    ) async throws -> Response {
        // 镜像站故障转移：hosts 声明多个域名时，连接级失败（超时/DNS/拒绝连接）自动切换下一个
        let candidates = mirrorCandidates(urlString, allowedHosts: allowedHosts)
        var lastURLError: URLError?
        for (index, candidate) in candidates.enumerated() {
            do {
                return try await performOnce(
                    method: method,
                    urlString: candidate,
                    headers: headers,
                    body: body,
                    contentType: contentType,
                    allowedHosts: allowedHosts,
                    sourceId: sourceId,
                    useSession: useSession,
                    timeoutRetry: index == 0
                )
            } catch let error as EngineError {
                // HTTP 状态、白名单等业务错误不转移镜像
                throw error
            } catch let urlError as URLError {
                lastURLError = urlError
                if index < candidates.count - 1 && Self.isMirrorFailoverEligible(urlError) {
                    continue
                }
                throw Self.mapURLError(urlError, url: candidate)
            } catch {
                throw EngineError.sslError(detail: error.localizedDescription)
            }
        }
        if let lastURLError {
            throw Self.mapURLError(lastURLError, url: urlString)
        }
        throw EngineError.networkUnavailable
    }

    private static let defaultUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    /// 判定响应是否为 Cloudflare 挑战页（用于 403 回退决策）
    private static func looksLikeChallenge(data: Data, headers: [String: String]) -> Bool {
        let lowered = headers.reduce(into: [:]) { acc, pair in
            acc[pair.key.lowercased()] = pair.value
        }
        if let mitigated = lowered["cf-mitigated"] {
            return mitigated.lowercased().contains("challenge")
        }
        return looksLikeChallengeHTML(String(data: data, encoding: .utf8) ?? "")
    }

    static func looksLikeChallengeHTML(_ html: String) -> Bool {
        guard !html.isEmpty else { return false }
        let lower = html.lowercased()
        let markers = ["challenge-platform", "cf-chl", "cf_chl", "just a moment", "请稍候", "/cdn-cgi/challenge"]
        return markers.contains { lower.contains($0) }
    }

    private static func webFetchFallback(
        url: URL,
        sourceId: String,
        sessions: SourceSessionStore
    ) async throws -> WebViewFetchResult {
        let cookies = await sessions.cookies(for: sourceId)
        let ua = await sessions.userAgent(for: sourceId)
        return try await WebViewFetchQueue.shared.fetch(url: url, cookies: cookies, userAgent: ua)
    }

    private static func isMirrorFailoverEligible(_ error: URLError) -> Bool {
        switch error.code {
        case .timedOut, .cannotFindHost, .cannotConnectToHost, .networkConnectionLost, .dnsLookupFailed:
            return true
        default:
            return false
        }
    }

    private static func mapURLError(_ error: URLError, url: String) -> EngineError {
        switch error.code {
        case .timedOut:
            return .timeout(url: url, seconds: 30)
        case .notConnectedToInternet, .networkConnectionLost:
            return .networkUnavailable
        default:
            return .sslError(detail: error.localizedDescription)
        }
    }

    /// 生成镜像候选地址：原地址优先，其后按 hosts 顺序替换主机名（去重）
    private func mirrorCandidates(_ urlString: String, allowedHosts: [String]) -> [String] {
        guard allowedHosts.count > 1,
              let comps = URLComponents(string: urlString),
              let host = comps.host else { return [urlString] }
        let current = AuthURLResolver.normalizedHost(host)
        var out = [urlString]
        for raw in allowedHosts {
            let normalized = AuthURLResolver.normalizedHost(raw)
            if normalized != current && !out.contains(where: {
                guard let c = URLComponents(string: $0), let h = c.host else { return false }
                return AuthURLResolver.normalizedHost(h) == normalized
            }) {
                var variant = comps
                variant.host = raw
                if let s = variant.string { out.append(s) }
            }
        }
        return out
    }

    private func performOnce(
        method: String,
        urlString: String,
        headers: [String: String]?,
        body: String?,
        contentType: String?,
        allowedHosts: [String],
        sourceId: String,
        useSession: Bool,
        timeoutRetry: Bool
    ) async throws -> Response {
        guard let url = URL(string: urlString) else {
            throw EngineError.invalidURL(urlString)
        }
        guard let scheme = url.scheme?.lowercased(), scheme == "https" else {
            throw EngineError.notHTTPS(url: urlString)
        }
        guard let rawHost = url.host else {
            throw EngineError.invalidURL(urlString)
        }
        let host = AuthURLResolver.normalizedHost(rawHost)
        let allowed = Set(allowedHosts.map { AuthURLResolver.normalizedHost($0) })
        if !allowed.contains(host) {
            throw EngineError.hostNotAllowed(host: host, sourceId: sourceId)
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        if let headers {
            for (k, v) in headers {
                request.setValue(v, forHTTPHeaderField: k)
            }
        }
        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            // api=2：优先使用登录 WebView 的真实 UA（cf_clearance 绑定 UA，必须一致）
            let ua = useSession ? await sessions.userAgent(for: sourceId) : nil
            request.setValue(
                ua ?? Self.defaultUserAgent,
                forHTTPHeaderField: "User-Agent"
            )
        }
        if let body {
            request.httpBody = body.data(using: .utf8)
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue(
                    contentType ?? "application/x-www-form-urlencoded; charset=utf-8",
                    forHTTPHeaderField: "Content-Type"
                )
            }
        }
        if useSession {
            if let cookieHeader = await sessions.cookieHeader(for: url, sourceId: sourceId),
               request.value(forHTTPHeaderField: "Cookie") == nil {
                request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
            }
        }

        let activeSession = useSession ? session : legacySession
        for attempt in 0..<2 {
            do {
                let (data, response) = try await activeSession.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw EngineError.networkUnavailable
                }
                let fields: [String: String] = http.allHeaderFields.reduce(into: [:]) { acc, pair in
                    if let key = pair.key as? String, let value = pair.value as? String {
                        acc[key] = value
                    }
                }
                if useSession {
                    let cookies = HTTPCookie.cookies(withResponseHeaderFields: fields, for: http.url ?? url)
                    await sessions.mergeCookies(cookies, for: sourceId)
                }
                guard (200...299).contains(http.statusCode) else {
                    // api=2 会话请求被 Cloudflare 挑战拦截（403）：回退到离屏 WKWebView 抓取，
                    // 真浏览器引擎自动执行挑战 JS，并回收 Cookie 与真实 UA
                    if useSession, http.statusCode == 403,
                       Self.looksLikeChallenge(data: data, headers: fields) {
                        if let fetched = try? await Self.webFetchFallback(
                            url: http.url ?? url,
                            sourceId: sourceId,
                            sessions: sessions
                        ) {
                            await sessions.mergeCookies(fetched.cookies, for: sourceId)
                            if let ua = fetched.userAgent, !ua.isEmpty {
                                await sessions.setUserAgent(ua, for: sourceId)
                            }
                            if !Self.looksLikeChallengeHTML(String(data: fetched.data, encoding: .utf8) ?? "") {
                                return Response(data: fetched.data, url: fetched.url, statusCode: 200, headers: [:])
                            }
                        }
                    }
                    throw EngineError.httpStatus(code: http.statusCode, url: urlString)
                }
                return Response(data: data, url: http.url ?? url, statusCode: http.statusCode, headers: fields)
            } catch let error as EngineError {
                throw error
            } catch let urlError as URLError {
                if urlError.code == .timedOut && timeoutRetry && attempt == 0 { continue }
                throw urlError
            } catch {
                throw EngineError.sslError(detail: error.localizedDescription)
            }
        }
        throw EngineError.timeout(url: urlString, seconds: 30)
    }
}
