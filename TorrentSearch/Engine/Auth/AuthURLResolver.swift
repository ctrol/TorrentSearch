import Foundation

/// api=2 握手/登录地址解析：强制 HTTPS 与 hosts 白名单
enum AuthURLResolver {
    /// 将 auth/login 中声明的地址解析为可请求的绝对 HTTPS URL。
    /// 允许绝对路径（https://...）或以 "/" 开头的相对路径（基于 search.url 的 origin）。
    static func resolve(_ raw: String, base: String, allowedHosts: [String]) throws -> String {
        let baseURL = try parseAbsolute(base, allowedHosts: allowedHosts)
        var components: URLComponents

        if raw.hasPrefix("https://") || raw.hasPrefix("http://") {
            guard let url = URL(string: raw) else {
                throw EngineError.authInvalid(reason: "无效地址：\(raw)")
            }
            guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
                throw EngineError.authInvalid(reason: "无效地址：\(raw)")
            }
            comps.fragment = nil
            components = comps
        } else if raw.hasPrefix("/") && !raw.hasPrefix("//") {
            guard let baseComp = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
                  let relComp = URLComponents(string: raw) else {
                throw EngineError.authInvalid(reason: "无法解析相对地址：\(raw)")
            }
            var comps = baseComp
            comps.path = relComp.path
            comps.query = relComp.query
            comps.fragment = nil
            components = comps
        } else {
            throw EngineError.authInvalid(reason: "地址必须为 https 绝对路径或以 / 开头的相对路径：\(raw)")
        }

        guard components.scheme?.lowercased() == "https",
              let rawHost = components.host else {
            throw EngineError.authInvalid(reason: "地址必须是白名单域名下的 HTTPS 地址：\(raw)")
        }
        // IDN 域名：URLComponents.host 可能返回 Unicode，而 URL.host / manifest.hosts 为 punycode
        let host = normalizedHost(rawHost)
        guard Set(allowedHosts.map { normalizedHost($0) }).contains(host) else {
            throw EngineError.authInvalid(reason: "地址必须是白名单域名下的 HTTPS 地址：\(raw)")
        }
        // 统一输出 punycode 主机名，保证 URL(string:) 与 WebView 加载不会因 Unicode 域名失败
        components.host = host
        return components.url?.absoluteString ?? components.string!
    }

    /// 将主机名统一规范化为 IDNA ASCII（punycode）小写形式
    static func normalizedHost(_ raw: String) -> String {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty, !lower.utf8.allSatisfy({ $0 < 128 }) else { return lower }
        return URL(string: "https://" + lower)?.host?.lowercased() ?? lower
    }

    /// 解析登录页地址；非法或超出白名单时返回 nil
    static func loginURL(for rule: SourceRule, hosts: [String]) -> String? {
        guard let raw = rule.login?.url else { return nil }
        return try? resolve(raw, base: rule.search.url, allowedHosts: hosts)
    }

    /// 校验并返回绝对 HTTPS URL
    static func parseAbsolute(_ raw: String, allowedHosts: [String]) throws -> URL {
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(), scheme == "https",
              let host = url.host,
              Set(allowedHosts.map { normalizedHost($0) }).contains(normalizedHost(host)) else {
            throw EngineError.authInvalid(reason: "基准地址必须是白名单域名下的 HTTPS 地址：\(raw)")
        }
        return url
    }
}
