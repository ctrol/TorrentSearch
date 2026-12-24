import Foundation
import WebKit

/// 是否启用常驻浏览器会话层：
/// 显式声明 browserMode=true 时启用；未声明时，api=2 且「需要登录、无 PoW 握手」的站点自动启用
/// （典型为 Cloudflare 挑战站：URLSession 无法执行挑战 JS，必须由真浏览器内核承载）
func shouldUseBrowserSession(rule: SourceRule) -> Bool {
    if let explicit = rule.browserMode { return explicit }
    return rule.login?.required == true && rule.auth == nil
}

/// 常驻 WebView 浏览器会话：把 WKWebView 当作 HTTP 客户端。
/// 登录验证通过后接管该 WebView，所有请求在页面上下文用 JS fetch 执行，
/// 自动继承真实 UA、Cookie、TLS 指纹与 Referer，彻底规避 Cloudflare 对 URLSession 的拦截。
@MainActor
final class BrowserSession {
    static let shared = BrowserSession()

    /// 强引用保活：WKWebView 不能在请求中途被释放（导航回调为弱引用）
    private static var engines: [String: BrowserEngine] = [:]

    struct Response {
        let data: Data
        let url: URL
        let statusCode: Int
        let headers: [String: String]
    }

    private init() {}

    /// 串行门闩：同一 WKWebView 上并发 JS fetch 与 warmUp 导航会互相打断，
    /// 用门闩保证同一时刻只有一个浏览器请求在执行，其余排队等待
    private let gate = BrowserFetchGate()

    private static func origin(of url: URL) -> URL {
        var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        comps?.path = ""
        comps?.query = nil
        comps?.fragment = nil
        return comps?.url ?? url
    }

    func isActive(sourceId: String) -> Bool {
        Self.engines[sourceId] != nil
    }

    /// 登录页通过验证后，直接接管该 WKWebView 作为常驻会话引擎
    func adopt(sourceId: String, webView: WKWebView, baseURL: URL, hosts: [String]) {
        let engine = BrowserEngine(sourceId: sourceId, webView: webView, baseURL: baseURL, hosts: hosts)
        Self.engines[sourceId] = engine
        Task { await engine.syncCookies() }
    }

    /// 失效时清除会话（重新登录会覆盖）
    func reset(sourceId: String) {
        Self.engines[sourceId] = nil
    }

    /// 确保引擎已就绪并完成首页加载
    func prepare(sourceId: String, baseURL: URL, hosts: [String]) async -> Bool {
        if let engine = Self.engines[sourceId] { return true }
        let engine = await BrowserEngine.make(sourceId: sourceId, baseURL: baseURL, hosts: hosts)
        Self.engines[sourceId] = engine
        return await engine.warmUp()
    }

    func request(
        sourceId: String,
        url: URL,
        method: String,
        headers: [String: String]?,
        body: String?,
        baseURL: URL,
        hosts: [String]
    ) async throws -> Response {
        await gate.acquire()
        do {
            let response = try await requestLocked(
                sourceId: sourceId,
                url: url,
                method: method,
                headers: headers,
                body: body,
                baseURL: baseURL,
                hosts: hosts
            )
            await gate.release()
            return response
        } catch {
            await gate.release()
            throw error
        }
    }

    private func requestLocked(
        sourceId: String,
        url: URL,
        method: String,
        headers: [String: String]?,
        body: String?,
        baseURL: URL,
        hosts: [String]
    ) async throws -> Response {
        guard await prepare(sourceId: sourceId, baseURL: Self.origin(of: baseURL), hosts: hosts) else {
            throw EngineError.loginRequired(sourceId: sourceId)
        }
        guard let engine = Self.engines[sourceId] else {
            throw EngineError.webFetchFailed(reason: "浏览器会话不可用")
        }
        var result = try await engine.fetch(url: url, method: method, headers: headers, body: body)
        if result.statusCode == 403 || Self.looksLikeChallenge(result.data) {
            // 挑战过期或策略变化：重新加载站点首页再试一次
            await engine.warmUp()
            result = try await engine.fetch(url: url, method: method, headers: headers, body: body)
        }
        await engine.syncCookies()
        return result
    }

    /// 图片等资源数据：优先走常驻浏览器会话，否则带会话 Cookie/站点 Referer 直连
    func fetchData(sourceId: String, url: URL) async -> Data? {
        let engine = Self.engines[sourceId]
        if let engine {
            await gate.acquire()
            let result = try? await engine.fetch(url: url, method: "GET", headers: nil, body: nil)
            await gate.release()
            if let result, result.statusCode == 200, !result.data.isEmpty {
                return result.data
            }
        }
        var request = URLRequest(url: url)
        if let cookie = await SourceSessionStore.shared.cookieHeader(for: url, sourceId: sourceId) {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        if let ua = await SourceSessionStore.shared.userAgent(for: sourceId) {
            request.setValue(ua, forHTTPHeaderField: "User-Agent")
        }
        // 防盗链 Referer 必须是来源站点（如 https://seedog.cc/），而不是图片域名自身
        let referer = engine?.baseURL.absoluteString ?? "https://\(url.host ?? "")/"
        request.setValue(referer, forHTTPHeaderField: "Referer")
        let (data, response) = (try? await URLSession.shared.data(for: request)) ?? (Data(), nil)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            return nil
        }
        return data.isEmpty ? nil : data
    }

    private static func looksLikeChallenge(_ data: Data) -> Bool {
        guard let text = String(data: data, encoding: .utf8) else { return false }
        let lower = text.lowercased()
        let markers = ["challenge-platform", "cf-chl", "cf_chl", "just a moment", "请稍候", "/cdn-cgi/challenge"]
        return markers.contains { lower.contains($0) }
    }
}

/// 单个源的常驻 WebView 引擎
@MainActor
private final class BrowserEngine {
    let sourceId: String
    let baseURL: URL
    let hosts: [String]
    let webView: WKWebView

    init(sourceId: String, webView: WKWebView, baseURL: URL, hosts: [String]) {
        self.sourceId = sourceId
        self.baseURL = baseURL
        self.hosts = hosts
        self.webView = webView
    }

    convenience init(sourceId: String, baseURL: URL, hosts: [String]) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1024, height: 1400), configuration: config)
        self.init(sourceId: sourceId, webView: webView, baseURL: baseURL, hosts: hosts)
    }

    /// 异步创建并注入已保存的会话 Cookie / UA（必须在 warmUp 前完成）
    static func make(sourceId: String, baseURL: URL, hosts: [String]) async -> BrowserEngine {
        let engine = BrowserEngine(sourceId: sourceId, baseURL: baseURL, hosts: hosts)
        if let ua = await SourceSessionStore.shared.userAgent(for: sourceId) {
            engine.webView.customUserAgent = ua
        }
        let cookies = await SourceSessionStore.shared.cookies(for: sourceId)
        for cookie in cookies {
            await engine.webView.configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
        }
        return engine
    }

    /// 加载站点首页，等待 Cloudflare 挑战自动通过（轮询标题，避免 delegate 生命周期问题）
    func warmUp() async -> Bool {
        webView.load(URLRequest(url: baseURL))
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard let title = try? await webView.evaluateJavaScript("document.title") as? String else { continue }
            let lower = title.lowercased()
            if lower.contains("just a moment") || lower.contains("请稍候") || lower.contains("attention required") {
                continue
            }
            if !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return true
            }
        }
        return false
    }

    /// 在页面上下文执行 JS fetch：继承同源 Cookie、真实 UA/TLS 指纹与自动 Referer
    func fetch(url: URL, method: String, headers: [String: String]?, body: String?) async throws -> BrowserSession.Response {
        var requestHeaders = headers ?? [:]
        // 与站点适配器一致：同源请求带 Referer，避免防盗链
        if requestHeaders["Referer"] == nil, url.host == baseURL.host {
            requestHeaders["Referer"] = baseURL.absoluteString
        }
        let urlJS = jsLiteral(url.absoluteString)
        let methodJS = jsLiteral(method.uppercased())
        let headersJS = jsLiteral(requestHeaders)
        let bodyJS = body.map { jsLiteral($0) } ?? "null"
        let errorPayload = "JSON.stringify({ status: 0, url: \(urlJS), error: String(e), headers: {} })"

        let core = """
        const resp = await fetch(\(urlJS), {
          method: \(methodJS),
          headers: \(headersJS),
          body: \(bodyJS),
          credentials: 'include',
          redirect: 'follow'
        });
        const buf = await resp.arrayBuffer();
        const bytes = new Uint8Array(buf);
        let bin = '';
        for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
        const hs = {};
        resp.headers.forEach((v, k) => { hs[k] = v; });
        const payload = JSON.stringify({ status: resp.status, url: resp.url, body: btoa(bin), headers: hs });
        """

        // 首选：callAsyncJavaScript 在 .client 内容世界执行 async 函数体并等待 Promise，
        // 不受页面 CSP（script-src 无 unsafe-eval）限制，也不会被页面脚本覆盖 fetch
        let asyncBody = """
        try {
          \(core)
          return payload;
        } catch (e) {
          return \(errorPayload);
        }
        """
        var raw: String?
        do {
            let result = try await webView.callAsyncJavaScript(
                asyncBody,
                arguments: [:],
                in: nil,
                in: .defaultClient
            )
            raw = result as? String
        } catch {
            raw = nil
        }

        // 兜底：某些站点 CSP / WebKit 版本下 callAsyncJavaScript 不返回结果，
        // 改为 evaluateJavaScript 启动异步 fetch（脚本本身只返回 "ok"），Swift 轮询全局槽位
        if raw == nil {
            let slot = "__tsr" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
            let starter = """
            (() => {
              window.\(slot) = null;
              (async () => {
                try {
                  \(core)
                  window.\(slot) = payload;
                } catch (e) {
                  window.\(slot) = \(errorPayload);
                }
              })();
              return "ok";
            })()
            """
            _ = try? await webView.evaluateJavaScript(starter)
            let deadline = Date().addingTimeInterval(30)
            while Date() < deadline {
                try? await Task.sleep(nanoseconds: 150_000_000)
                if let value = try? await webView.evaluateJavaScript("window.\(slot)") as? String {
                    _ = try? await webView.evaluateJavaScript("delete window.\(slot)")
                    raw = value
                    break
                }
            }
        }

        guard let raw,
              let json = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else {
            throw EngineError.webFetchFailed(reason: "浏览器请求返回无法解析（callAsyncJavaScript 与轮询兜底均失败）")
        }
        let status = (obj["status"] as? Int) ?? 0
        if status == 0 {
            throw EngineError.webFetchFailed(reason: (obj["error"] as? String) ?? "浏览器请求失败")
        }
        let bodyB64 = (obj["body"] as? String) ?? ""
        let data = Data(base64Encoded: bodyB64) ?? Data()
        let finalURL = URL(string: (obj["url"] as? String) ?? "") ?? url
        let respHeaders = (obj["headers"] as? [String: String]) ?? [:]
        return BrowserSession.Response(data: data, url: finalURL, statusCode: status, headers: respHeaders)
    }

    /// 生成安全的 JS 字面量：使用 JSONEncoder 支持顶层 String / Dictionary，
    /// 避免 NSJSONSerialization 对顶层字符串抛出 ObjC 异常（try? 无法捕获）导致崩溃
    private func jsLiteral<T: Encodable>(_ value: T) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let str = String(data: data, encoding: .utf8) else { return "null" }
        return str
    }

    func syncCookies() async {
        let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        let matched = cookies.filter { cookie in
            let trimmed = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let domain = AuthURLResolver.normalizedHost(trimmed)
            return hosts.contains(domain) || hosts.contains { $0.hasSuffix("." + domain) }
        }
        await SourceSessionStore.shared.mergeCookies(matched, for: sourceId)
        let ua = (try? await webView.evaluateJavaScript("navigator.userAgent") as? String) ?? nil
        if let ua, !ua.isEmpty {
            await SourceSessionStore.shared.setUserAgent(ua, for: sourceId)
        }
    }
}

/// 常驻 WebView 请求串行门闩：避免热更新导航打断进行中的 JS fetch
private actor BrowserFetchGate {
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if !busy {
            busy = true
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        if let next = waiters.first {
            waiters.removeFirst()
            next.resume()
        } else {
            busy = false
        }
    }
}
