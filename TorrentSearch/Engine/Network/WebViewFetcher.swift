import Foundation
import WebKit

/// 离屏 WKWebView 抓取结果
struct WebViewFetchResult {
    let data: Data
    let url: URL
    let userAgent: String?
    let cookies: [HTTPCookie]
}

/// 403 挑战回退抓取队列：同一 URL 并发请求去重，串行执行
actor WebViewFetchQueue {
    static let shared = WebViewFetchQueue()

    private var inFlight: [URL: Task<WebViewFetchResult, Error>] = [:]

    func fetch(url: URL, cookies: [HTTPCookie], userAgent: String?) async throws -> WebViewFetchResult {
        if let existing = inFlight[url] {
            return try await existing.value
        }
        let task = Task<WebViewFetchResult, Error> {
            try await WebViewPageLoader.load(url: url, cookies: cookies, userAgent: userAgent)
        }
        inFlight[url] = task
        defer { inFlight[url] = nil }
        return try await task.value
    }
}

/// 用真实浏览器引擎加载页面：自动执行 Cloudflare 挑战 JS，
/// 拿回最终 HTML，并回收 Cookie 与真实 User-Agent（cf_clearance 绑定 UA）
@MainActor
private final class WebViewPageLoader: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<WebViewFetchResult, Error>?
    private var targetURL: URL?
    private var finished = false

    /// 存活中的 loader 注册表：WKWebView 对 navigationDelegate 是弱引用，
    /// 若无强引用，loader 会在 start() 返回后立即释放，导致 continuation 永不恢复（请求永久挂起）
    private static var active: [ObjectIdentifier: WebViewPageLoader] = [:]

    static func load(url: URL, cookies: [HTTPCookie], userAgent: String?) async throws -> WebViewFetchResult {
        try await withCheckedThrowingContinuation { continuation in
            Task { @MainActor in
                let loader = WebViewPageLoader()
                Self.active[ObjectIdentifier(loader)] = loader
                loader.start(url: url, cookies: cookies, userAgent: userAgent, continuation: continuation)
            }
        }
    }

    private func start(
        url: URL,
        cookies: [HTTPCookie],
        userAgent: String?,
        continuation: CheckedContinuation<WebViewFetchResult, Error>
    ) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1024, height: 1400), configuration: config)
        webView.navigationDelegate = self
        if let userAgent {
            webView.customUserAgent = userAgent
        }
        let store = config.websiteDataStore.httpCookieStore
        for cookie in cookies {
            store.setCookie(cookie)
        }
        self.webView = webView
        self.targetURL = url
        self.continuation = continuation
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        webView.load(request)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            self?.finish(.failure(EngineError.networkUnavailable))
        }
    }

    private func finish(_ result: Result<WebViewFetchResult, Error>) {
        guard !finished else { return }
        finished = true
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView = nil
        Self.active.removeValue(forKey: ObjectIdentifier(self))
        continuation?.resume(with: result)
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { [weak self] in
            // 等挑战 JS 与首屏渲染完成
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self, let wv = self.webView else { return }
            do {
                let html = (try await wv.evaluateJavaScript("document.documentElement.outerHTML") as? String) ?? ""
                let ua = (try? await wv.evaluateJavaScript("navigator.userAgent") as? String) ?? nil
                let cookies = await wv.configuration.websiteDataStore.httpCookieStore.allCookies()
                self.finish(.success(WebViewFetchResult(
                    data: Data(html.utf8),
                    url: wv.url ?? self.targetURL ?? URL(fileURLWithPath: "/"),
                    userAgent: ua,
                    cookies: cookies
                )))
            } catch {
                self.finish(.failure(EngineError.webFetchFailed(reason: "WebView 抓取失败: \(error.localizedDescription)")))
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(.failure(EngineError.webFetchFailed(reason: "WebView 加载失败: \(error.localizedDescription)")))
    }
}
