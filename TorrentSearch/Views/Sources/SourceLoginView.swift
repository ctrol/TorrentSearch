import SwiftUI
import WebKit

/// 持有登录 WebView，便于验证通过后将其移交给常驻浏览器会话层
private final class LoginWebViewHolder: ObservableObject {
    var webView: WKWebView?
}

/// 内嵌登录页：用户在 WebView 中自行登录，完成后仅导出该源白名单域名的 Cookie
struct SourceLoginView: View {
    let source: InstalledSource
    let loginURL: URL
    /// 握手完成后已持有的会话 Cookie（如 browser_verified），注入 WebView 跳过安全验证
    var initialCookies: [HTTPCookie]
    var onSaved: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @StateObject private var webHolder = LoginWebViewHolder()
    @State private var collectedCookies: [HTTPCookie] = []
    @State private var collectedUserAgent: String?
    @State private var reloadToken = 0
    @State private var message = "在页面中完成验证/登录，然后点击「保存登录状态」。账号凭据不会离开本机。"

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)

                SourceLoginWebView(
                    url: loginURL,
                    hosts: source.manifest.hosts,
                    initialCookies: initialCookies,
                    reloadToken: reloadToken,
                    webHolder: webHolder,
                    onCookies: { collectedCookies = $0 },
                    onUserAgent: { collectedUserAgent = $0 }
                )
                .id(source.manifest.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                HStack(spacing: 12) {
                    Button("刷新页面") { reloadToken += 1 }
                        .buttonStyle(.bordered)
                    Button("保存登录状态") {
                        Task {
                            await SourceSessionStore.shared.mergeCookies(
                                collectedCookies, for: source.manifest.id
                            )
                            if let ua = collectedUserAgent {
                                // cf_clearance 绑定 UA：请求必须使用同一 User-Agent
                                await SourceSessionStore.shared.setUserAgent(ua, for: source.manifest.id)
                            }
                            // 接管已通过验证的 WebView 作为常驻浏览器会话，后续请求不再走 URLSession
                            if let webView = webHolder.webView {
                                await BrowserSession.shared.adopt(
                                    sourceId: source.manifest.id,
                                    webView: webView,
                                    baseURL: loginURL,
                                    hosts: source.manifest.hosts
                                )
                            }
                            onSaved?()
                            dismiss()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(collectedCookies.isEmpty)
                }
                .padding(12)
            }
            .navigationTitle("登录 \(source.manifest.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

private struct SourceLoginWebView: UIViewRepresentable {
    let url: URL
    let hosts: [String]
    let initialCookies: [HTTPCookie]
    let reloadToken: Int
    let webHolder: LoginWebViewHolder
    let onCookies: ([HTTPCookie]) -> Void
    let onUserAgent: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(hosts: hosts, webHolder: webHolder, onCookies: onCookies, onUserAgent: onUserAgent)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        // 使用非持久化存储，避免污染系统默认 WebView 数据；登录后由 App 显式导出 Cookie 到 Keychain
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        context.coordinator.webHolder.webView = webView
        // 注入握手 Cookie 后再加载，避免站点直接返回安全验证页
        let store = config.websiteDataStore.httpCookieStore
        for cookie in initialCookies {
            store.setCookie(cookie)
        }
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        guard reloadToken != context.coordinator.lastReloadToken else { return }
        context.coordinator.lastReloadToken = reloadToken
        if reloadToken > 0 {
            uiView.reload()
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastReloadToken = 0
        private let hosts: [String]
        private let webHolder: LoginWebViewHolder
        private let onCookies: ([HTTPCookie]) -> Void
        private let onUserAgent: (String) -> Void

        init(hosts: [String], webHolder: LoginWebViewHolder, onCookies: @escaping ([HTTPCookie]) -> Void, onUserAgent: @escaping (String) -> Void) {
            self.hosts = hosts.map { AuthURLResolver.normalizedHost($0) }
            self.webHolder = webHolder
            self.onCookies = onCookies
            self.onUserAgent = onUserAgent
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self else { return }
                let matched = cookies.filter { cookie in
                    let trimmed = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
                    let domain = AuthURLResolver.normalizedHost(trimmed)
                    return self.hosts.contains(domain) || self.hosts.contains { $0.hasSuffix("." + domain) }
                }.sorted { "\($0.domain)\($0.name)" < "\($1.domain)\($1.name)" }
                self.onCookies(matched)
            }
            // 记录 WebView 真实 UA：cf_clearance 与 UA 绑定，后续请求必须复用
            webView.evaluateJavaScript("navigator.userAgent") { [weak self] result, _ in
                if let ua = result as? String, !ua.isEmpty {
                    self?.onUserAgent(ua)
                }
            }
        }
    }
}
