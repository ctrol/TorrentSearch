import Foundation

/// 网络客户端：HTTPS 强制 + hosts 白名单 + 可选 Cookie 握手
actor SourceHTTPClient {
    static let shared = SourceHTTPClient()

    private let session: URLSession
    private var lastHandshake: [String: Date] = [:]

    private init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        // 同一 session 内共享 Cookie，供握手后自动携带
        config.httpCookieStorage = HTTPCookieStorage()
        config.httpAdditionalHeaders = [
            "Accept": "text/html,application/json,*/*"
        ]
        session = URLSession(configuration: config)
    }

    struct Response {
        let data: Data
        let url: URL
        let statusCode: Int
    }

    func get(
        urlString: String,
        headers: [String: String]?,
        allowedHosts: [String],
        sourceId: String,
        handshake: SourceRule.HandshakeConfig? = nil
    ) async throws -> Response {
        if let handshake {
            try await performHandshake(handshake, allowedHosts: allowedHosts, sourceId: sourceId)
        }

        do {
            return try await request(
                method: "GET",
                urlString: urlString,
                headers: headers,
                allowedHosts: allowedHosts,
                sourceId: sourceId
            )
        } catch let error as EngineError {
            // 若站点 Cookie 失效触发 429，重新握手后重试一次
            if case .httpStatus(429, _) = error, let handshake {
                try await performHandshake(handshake, allowedHosts: allowedHosts, sourceId: sourceId, force: true)
                return try await request(
                    method: "GET",
                    urlString: urlString,
                    headers: headers,
                    allowedHosts: allowedHosts,
                    sourceId: sourceId
                )
            }
            throw error
        }
    }

    private func performHandshake(
        _ config: SourceRule.HandshakeConfig,
        allowedHosts: [String],
        sourceId: String,
        force: Bool = false
    ) async throws {
        if !force, let last = lastHandshake[sourceId], Date().timeIntervalSince(last) < 30 {
            return
        }
        let method = (config.method ?? "POST").uppercased()
        _ = try await request(
            method: method,
            urlString: config.url,
            headers: config.headers,
            allowedHosts: allowedHosts,
            sourceId: sourceId
        )
        lastHandshake[sourceId] = Date()
    }

    private func request(
        method: String,
        urlString: String,
        headers: [String: String]?,
        allowedHosts: [String],
        sourceId: String
    ) async throws -> Response {
        guard let url = URL(string: urlString) else {
            throw EngineError.invalidURL(urlString)
        }

        guard let scheme = url.scheme?.lowercased(), scheme == "https" else {
            throw EngineError.notHTTPS(url: urlString)
        }

        guard let host = url.host?.lowercased() else {
            throw EngineError.invalidURL(urlString)
        }

        let allowed = Set(allowedHosts.map { $0.lowercased() })
        // 允许精确匹配或带 www. 的变体简单处理：hosts 列表需自行写全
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

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw EngineError.networkUnavailable
            }
            guard (200...299).contains(http.statusCode) else {
                throw EngineError.httpStatus(code: http.statusCode, url: urlString)
            }
            return Response(data: data, url: http.url ?? url, statusCode: http.statusCode)
        } catch let error as EngineError {
            throw error
        } catch let urlError as URLError {
            switch urlError.code {
            case .timedOut:
                throw EngineError.timeout(url: urlString, seconds: 15)
            case .notConnectedToInternet, .networkConnectionLost:
                throw EngineError.networkUnavailable
            case .serverCertificateUntrusted, .secureConnectionFailed:
                throw EngineError.sslError(detail: urlError.localizedDescription)
            default:
                throw EngineError.sslError(detail: urlError.localizedDescription)
            }
        } catch {
            throw EngineError.sslError(detail: error.localizedDescription)
        }
    }
}
