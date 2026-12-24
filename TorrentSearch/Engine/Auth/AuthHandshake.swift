import Foundation

/// api=2 请求编排：声明式握手（RSW PoW）+ 会话 Cookie + 自动重验 + 登录态检测
actor AuthHandshake {
    static let shared = AuthHandshake()

    private let client = SourceHTTPClient.shared
    private let sessions = SourceSessionStore.shared
    /// 握手成功缓存，避免每个搜索页/详情页重复计算 PoW
    private var lastHandshake: [String: Date] = [:]
    private let handshakeTTL: TimeInterval = 240

    func request(
        method: String,
        urlString: String,
        headers: [String: String]?,
        body: String?,
        contentType: String?,
        rule: SourceRule,
        source: InstalledSource
    ) async throws -> SourceHTTPClient.Response {
        let sourceId = source.manifest.id
        let hosts = source.manifest.hosts
        let auth = rule.auth
        let isPOW = auth?.type == "pow-rsw"

        if isPOW && !isHandshakeFresh(for: sourceId) {
            try await performHandshake(auth!, rule: rule, source: source)
        }

        let response = try await send(
            method: method,
            urlString: urlString,
            headers: headers,
            body: body,
            contentType: contentType,
            hosts: hosts,
            sourceId: sourceId,
            rule: rule
        )
        try detectLoginPage(response, rule: rule, sourceId: sourceId)

        if isPOW && isVerificationPage(response.data, keyword: auth?.verifyKeyword) {
            // 站点要求重新验证：强制重握手后重试一次
            try await performHandshake(auth!, rule: rule, source: source, force: true)
            let retry = try await send(
                method: method,
                urlString: urlString,
                headers: headers,
                body: body,
                contentType: contentType,
                hosts: hosts,
                sourceId: sourceId,
                rule: rule
            )
            try detectLoginPage(retry, rule: rule, sourceId: sourceId)
            if isVerificationPage(retry.data, keyword: auth?.verifyKeyword) {
                throw EngineError.authLimitExceeded(reason: "重新验证后仍返回安全验证页")
            }
            return retry
        }
        return response
    }

    // MARK: - Login support

    /// 打开登录 WebView 前调用：确保 PoW 握手已完成，并返回该源会话中已有的 Cookie，
    /// 用于注入 WKWebView，避免登录页直接被站点安全验证拦截。
    func prepareForLogin(rule: SourceRule, source: InstalledSource) async throws -> [HTTPCookie] {
        if rule.auth?.type == "pow-rsw", !isHandshakeFresh(for: source.manifest.id) {
            try await performHandshake(rule.auth!, rule: rule, source: source)
        }
        return await sessions.cookies(for: source.manifest.id)
    }

    // MARK: - Private

    private func send(
        method: String,
        urlString: String,
        headers: [String: String]?,
        body: String?,
        contentType: String?,
        hosts: [String],
        sourceId: String,
        rule: SourceRule
    ) async throws -> SourceHTTPClient.Response {
        // 常驻 WebView 浏览器会话层：页面上下文 JS fetch，继承真实浏览器指纹与 Cookie
        if shouldUseBrowserSession(rule: rule),
           let baseURL = URL(string: rule.search.url),
           let url = URL(string: urlString) {
            let browser = try await BrowserSession.shared.request(
                sourceId: sourceId,
                url: url,
                method: method,
                headers: headers,
                body: body,
                baseURL: baseURL,
                hosts: hosts
            )
            return SourceHTTPClient.Response(
                data: browser.data,
                url: browser.url,
                statusCode: browser.statusCode,
                headers: browser.headers
            )
        }
        return try await client.sessionRequest(
            method: method,
            urlString: urlString,
            headers: headers,
            body: body,
            contentType: contentType,
            allowedHosts: hosts,
            sourceId: sourceId
        )
    }

    private func isHandshakeFresh(for sourceId: String) -> Bool {
        guard let at = lastHandshake[sourceId] else { return false }
        return Date().timeIntervalSince(at) < handshakeTTL
    }

    private func performHandshake(
        _ auth: SourceRule.AuthConfig,
        rule: SourceRule,
        source: InstalledSource,
        force: Bool = false
    ) async throws {
        let sourceId = source.manifest.id
        if !force && isHandshakeFresh(for: sourceId) { return }

        let hosts = source.manifest.hosts
        let challengePath = auth.challengeUrl ?? "/res/pow"
        let submitPath = auth.submitUrl ?? challengePath
        let challengeURL = try AuthURLResolver.resolve(challengePath, base: rule.search.url, allowedHosts: hosts)
        let submitURL = try AuthURLResolver.resolve(submitPath, base: rule.search.url, allowedHosts: hosts)
        let maxSteps = min(max(1, auth.maxSteps ?? 500_000), 1_000_000)
        let maxAttempts = min(max(1, auth.maxAttempts ?? 2), 5)
        let idField = auth.idField ?? "challenge_id"

        var lastReason = "未知原因"
        for _ in 0..<maxAttempts {
            if Task.isCancelled { throw EngineError.cancelled }
            do {
                let challenge = try await send(
                    method: auth.challengeMethod ?? "GET",
                    urlString: challengeURL,
                    headers: nil,
                    body: nil,
                    contentType: nil,
                    hosts: hosts,
                    sourceId: sourceId,
                    rule: rule
                )
                guard let json = try? JSONSerialization.jsonObject(with: challenge.data) as? [String: Any],
                      let N = json["N"] as? String,
                      let x = json["x"] as? String,
                      let t = (json["t"] as? NSNumber)?.intValue else {
                    lastReason = "挑战响应不是有效的 PoW JSON"
                    continue
                }
                guard t > 0 && t <= maxSteps else {
                    throw EngineError.authInvalid(reason: "挑战步数 \(t) 超出允许上限 \(maxSteps)")
                }
                let challengeId = json[idField] as? String ?? ""
                let y = try await PoWSolver.solveRSW(N: N, x: x, t: t)

                let placeholders: [String: String] = [
                    "{y}": y,
                    "{id}": challengeId,
                    "{challenge_id}": challengeId,
                    "{N}": N,
                    "{x}": x,
                    "{t}": String(t)
                ]
                let fields = auth.submitFields ?? ["y": "{y}", "id": "{challenge_id}"]
                let resolved = fields.mapValues { raw in
                    placeholders.reduce(raw) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
                }
                let submit = try await send(
                    method: auth.submitMethod ?? "POST",
                    urlString: submitURL,
                    headers: nil,
                    body: formEncode(resolved),
                    contentType: "application/x-www-form-urlencoded; charset=utf-8",
                    hosts: hosts,
                    sourceId: sourceId,
                    rule: rule
                )
                if let result = try? JSONSerialization.jsonObject(with: submit.data) as? [String: Any],
                   let success = result["success"] as? Bool, !success {
                    lastReason = "站点拒绝验证结果"
                    continue
                }
                lastHandshake[sourceId] = Date()
                return
            } catch let error as EngineError {
                switch error {
                case .authInvalid, .authUnsupported, .hostNotAllowed, .notHTTPS, .cancelled:
                    throw error
                default:
                    lastReason = error.localizedDescription
                }
            } catch {
                lastReason = error.localizedDescription
            }
        }
        throw EngineError.authLimitExceeded(reason: lastReason)
    }

    private func detectLoginPage(
        _ response: SourceHTTPClient.Response,
        rule: SourceRule,
        sourceId: String
    ) throws {
        guard rule.login?.required == true else { return }
        let keyword = rule.login?.detectKeyword ?? "未登录"
        let text = String(data: response.data, encoding: .utf8) ?? ""
        let range = text.range(of: "<title[^>]*>(.*?)</title>", options: [.regularExpression, .caseInsensitive])
        let title = range.map { String(text[$0]) } ?? ""
        if title.contains(keyword) {
            throw EngineError.loginRequired(sourceId: sourceId)
        }
    }

    private func isVerificationPage(_ data: Data, keyword: String?) -> Bool {
        let text = String(data: data, encoding: .utf8) ?? ""
        let range = text.range(of: "<title[^>]*>(.*?)</title>", options: [.regularExpression, .caseInsensitive])
        let title = range.map { String(text[$0]) } ?? ""
        if let keyword, !keyword.isEmpty {
            return title.contains(keyword) || text.contains("powSolve")
        }
        return title.contains("浏览器安全验证") || text.contains("powSolve")
    }

    private func formEncode(_ fields: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return fields.map { key, value in
            let ek = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let ev = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(ek)=\(ev)"
        }.joined(separator: "&")
    }
}
