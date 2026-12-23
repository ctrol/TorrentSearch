import Foundation

/// 网络客户端：HTTPS 强制 + hosts 白名单
actor SourceHTTPClient {
    static let shared = SourceHTTPClient()

    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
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
        request.httpMethod = "GET"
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
