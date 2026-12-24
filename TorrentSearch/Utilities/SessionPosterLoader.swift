import UIKit

/// 带会话上下文的海报加载器：api=2 浏览器会话源走常驻 WebView（或带 Cookie/Referer 请求），
/// 避免图床防盗链 / Cloudflare 拦截导致首页海报全占位
@MainActor
enum SessionPosterLoader {
    private static let cache = NSCache<NSString, UIImage>()

    static func image(url: URL, sourceId: String) async -> UIImage? {
        let key = url.absoluteString as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let data = await BrowserSession.shared.fetchData(sourceId: sourceId, url: url),
              let image = UIImage(data: data) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }

    static func clearCache() {
        cache.removeAllObjects()
    }
}
