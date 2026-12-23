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
            request.setValue(
                "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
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
                    throw EngineError.httpStatus(code: http.statusCode, url: urlString)
                }
                return Response(data: data, url: http.url ?? url, statusCode: http.statusCode, headers: fields)
            } catch let error as EngineError {
                throw error
            } catch let urlError as URLError {
                if urlError.code == .timedOut && attempt == 0 { continue }
                switch urlError.code {
                case .timedOut:
                    throw EngineError.timeout(url: urlString, seconds: 30)
                case .notConnectedToInternet, .networkConnectionLost:
                    throw EngineError.networkUnavailable
                default:
                    throw EngineError.sslError(detail: urlError.localizedDescription)
                }
            } catch {
                throw EngineError.sslError(detail: error.localizedDescription)
            }
        }
        throw EngineError.timeout(url: urlString, seconds: 30)
    }
}
