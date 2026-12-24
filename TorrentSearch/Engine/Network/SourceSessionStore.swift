import Foundation

/// 按 sourceId 隔离的 Cookie 会话，持久化到 Keychain
actor SourceSessionStore {
    static let shared = SourceSessionStore()

    private var memory: [String: [HTTPCookie]] = [:]
    private var memoryUA: [String: String] = [:]
    private let keyPrefix = "source_cookies_"
    private let uaPrefix = "source_ua_"

    private init() {}

    /// 登录 WebView 使用的真实 User-Agent：cf_clearance 绑定 UA，后续请求必须一致
    func userAgent(for sourceId: String) -> String? {
        if let ua = memoryUA[sourceId] { return ua }
        guard let data = KeychainStore.load(for: uaPrefix + sourceId),
              let ua = String(data: data, encoding: .utf8), !ua.isEmpty else { return nil }
        memoryUA[sourceId] = ua
        return ua
    }

    func setUserAgent(_ ua: String?, for sourceId: String) {
        memoryUA[sourceId] = ua
        if let ua, let data = ua.data(using: .utf8) {
            try? KeychainStore.save(data, for: uaPrefix + sourceId)
        } else {
            KeychainStore.remove(for: uaPrefix + sourceId)
        }
    }

    func cookies(for sourceId: String) -> [HTTPCookie] {
        if let cached = memory[sourceId] { return cached }
        guard let data = KeychainStore.load(for: keyPrefix + sourceId),
              let plist = try? PropertyListSerialization.propertyList(
                  from: data, options: [], format: nil
              ) as? [[String: Any]] else {
            memory[sourceId] = []
            return []
        }
        let cookies = plist.compactMap { dict -> HTTPCookie? in
            var props: [HTTPCookiePropertyKey: Any] = [:]
            for (k, v) in dict {
                props[HTTPCookiePropertyKey(rawValue: k)] = v
            }
            return HTTPCookie(properties: props)
        }
        memory[sourceId] = cookies
        return cookies
    }

    func mergeCookies(_ newCookies: [HTTPCookie], for sourceId: String) {
        guard !newCookies.isEmpty else { return }
        var existing = cookies(for: sourceId)
        for cookie in newCookies {
            existing.removeAll {
                $0.name == cookie.name && $0.domain == cookie.domain && $0.path == cookie.path
            }
            existing.append(cookie)
        }
        memory[sourceId] = existing
        persist(sourceId: sourceId)
    }

    func hasCookie(named name: String, for sourceId: String) -> Bool {
        cookies(for: sourceId).contains { $0.name == name }
    }

    func clear(sourceId: String) {
        memory[sourceId] = []
        memoryUA[sourceId] = nil
        KeychainStore.remove(for: keyPrefix + sourceId)
        KeychainStore.remove(for: uaPrefix + sourceId)
    }

    func cookieHeader(for url: URL, sourceId: String) -> String? {
        let host = AuthURLResolver.normalizedHost(url.host ?? "")
        let path = url.path.isEmpty ? "/" : url.path
        let pairs = cookies(for: sourceId).filter { cookie in
            if let expires = cookie.expiresDate, expires < Date() { return false }
            let trimmed = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let domain = AuthURLResolver.normalizedHost(trimmed)
            guard !domain.isEmpty, host == domain || host.hasSuffix("." + domain) else { return false }
            return path.hasPrefix(cookie.path)
        }.map { "\($0.name)=\($0.value)" }
        return pairs.isEmpty ? nil : pairs.joined(separator: "; ")
    }

    private func persist(sourceId: String) {
        let plist = cookies(for: sourceId).compactMap { cookie -> [String: Any]? in
            guard let props = cookie.properties else { return nil }
            var dict: [String: Any] = [:]
            for (key, value) in props { dict[key.rawValue] = value }
            return dict
        }
        guard let data = try? PropertyListSerialization.data(
            fromPropertyList: plist, format: .xml, options: 0
        ) else { return }
        try? KeychainStore.save(data, for: keyPrefix + sourceId)
    }
}
