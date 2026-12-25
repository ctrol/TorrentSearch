import Foundation

/// 搜索规则（rule.json）
struct SourceRule: Codable {
    let api: Int
    let search: SearchConfig
    let list: ListConfig
    let detail: DetailConfig?
    /// api=2 可选：站点握手声明（如 RSW PoW 验证）
    let auth: AuthConfig?
    /// api=2 可选：站点登录声明
    let login: LoginConfig?
    /// 可选：首页推荐声明（最新/热门影视，含海报）
    let home: HomeConfig?
    /// api=2 可选：强制使用常驻 WebView 浏览器会话层（Cloudflare 等 JS 挑战站）
    let browserMode: Bool?

    struct SearchConfig: Codable {
        let method: String?
        let url: String
        let headers: [String: String]?
        /// api=2：请求体模板，支持 {query}、{page}、{y}、{id}、{challenge_id}
        let body: String?
        /// api=2：请求体 MIME 类型，默认 application/x-www-form-urlencoded
        let contentType: String?
        let encoding: String?
        let pageStart: Int?
    }

    /// api=2：声明式握手配置，具体求解由 App 通用能力执行
    struct AuthConfig: Codable {
        /// 当前支持 "pow-rsw"
        let type: String
        /// 挑战地址，支持绝对路径或相对 search.url 的路径
        let challengeUrl: String?
        /// 提交地址，缺省沿用 challengeUrl
        let submitUrl: String?
        /// 挑战方法，默认 GET
        let challengeMethod: String?
        /// 提交方法，默认 POST
        let submitMethod: String?
        /// 挑战响应中挑战 id 的字段名，默认 challenge_id
        let idField: String?
        /// 提交字段模板，如 {"y": "{y}", "id": "{challenge_id}"}
        let submitFields: [String: String]?
        /// 判定响应为验证页的关键词，默认 "浏览器安全验证"
        let verifyKeyword: String?
        /// 最多握手重试次数，默认 2
        let maxAttempts: Int?
        /// PoW 最大计算步数上限，默认 500000（防止恶意模块消耗设备算力）
        let maxSteps: Int?
    }

    /// api=2：声明式登录配置
    struct LoginConfig: Codable {
        let required: Bool?
        /// 登录页地址，绝对路径或相对路径
        let url: String?
        /// 判定响应为「未登录」的关键词，默认 "未登录"
        let detectKeyword: String?
    }

    struct ListConfig: Codable {
        let type: String // "html" | "json"
        let item: String
        let fields: [String: FieldConfig]
        /// api=2 可选：从 HTML 内嵌 <script> 中按正则提取 JSON 片段（第 1 捕获组），再按 json 解析
        let scriptPattern: String?
        /// api=2 可选：用记录字段渲染详情 URL 模板，如 "https://host/{dir}/{id}"
        let detailUrlTemplate: String?
        /// api=2 可选：对候选节点的 href 做整串正则匹配，过滤导航/分类链接（如 "^/movies/\\d+/?$"）
        let itemHrefPattern: String?
        /// api=2 可选：候选节点内部必须包含该 CSS 选择器才保留（如 "a[href*='/link_start/?seed_id=']"）
        let itemContainsSelector: String?
    }

    struct FieldConfig: Codable {
        let selector: String?
        let attr: String?
        let path: String?
        let transforms: [TransformSpec]?
    }

    struct DetailConfig: Codable {
        let enabled: Bool?
        /// 详情页列表规则（与 list 同结构）
        let list: ListConfig?
        /// 详情页响应编码，缺省沿用 search.encoding
        let encoding: String?
        /// 最多展开多少个详情页，防止请求过多
        let maxItems: Int?
        /// 是否在详情条目标题前拼接搜索结果标题，默认 true
        let titlePrefix: Bool?
        /// 磁力中转解析（App 1.4.0+）：条目磁力不在详情页内、需再抓一页提取时声明
        let magnetResolve: MagnetResolveConfig?
    }

    /// magnetResolve：条目磁力中转页解析声明（api=2，App 1.4.0+）。
    /// 典型场景：详情页条目只有 `/link_start/?seed_id=N` 中转链接，
    /// 磁力需抓取该页后从内嵌脚本（如 `const data="base64"`）解码获得。
    struct MagnetResolveConfig: Codable {
        /// 中转页地址模板，用条目字段渲染，如 "https://host/link_start/?seed_id={seed_id}"
        let urlTemplate: String?
        /// 或直接取条目某字段值作为中转页地址（字段值建议先 toAbsolute）
        let urlField: String?
        /// 磁力提取正则，取第 1 捕获组；缺省先匹配 `const data="base64"`，失败再回退明文 magnet:
        let pattern: String?
        /// 第 1 捕获组的编码："base64"（默认）或 "plain"
        let encoding: String?
        /// 每个详情页最多解析多少条中转页，缺省 8，上限 50
        let maxItems: Int?
    }

    /// 首页推荐配置：抓取站点首页（或指定页），按栏目解析出影视列表与海报
    struct HomeConfig: Codable {
        let enabled: Bool?
        /// 首页地址，绝对 URL 或相对 search.url 站点的路径，缺省 "/"
        let url: String?
        let encoding: String?
        /// 栏目数上限，默认 6
        let maxSections: Int?
        let sections: [HomeSectionConfig]
    }

    struct HomeSectionConfig: Codable {
        /// 栏目标题（静态），titlePath 与 title 至少提供一个
        let title: String?
        /// 从栏目对象中取栏目标题的字段路径（如 "ht"）
        let titlePath: String?
        /// 栏目类型："json"（可配合 scriptPattern 提取内嵌 JSON）或 "html"（CSS 选择器，App 1.1.7+）
        let type: String
        /// json：从 JSON 根定位「栏目数组」的点路径；html：条目的 CSS 选择器
        let item: String?
        /// 从 HTML 内嵌脚本提取 JSON 的正则（第 1 捕获组），仅 type=json
        let scriptPattern: String?
        /// 栏目对象内到列式数据的点路径，缺省为栏目对象本身（仅 type=json）
        let rowItem: String?
        /// 行字段定义（title 必需；note/score/dir/hid 等自由命名；json 用 path，html 用 selector+attr）
        let fields: [String: FieldConfig]
        /// 海报地址模板，用行字段渲染；未声明时回退到 poster 字段
        let posterTemplate: String?
        /// 影片页地址模板；未声明时回退到 link / detailUrl 字段
        let detailUrlTemplate: String?
        /// 海报不在列表页时：进入各条目详情页抓取海报（App 1.3.0+，仅 type=html）
        let posterDetail: PosterDetailConfig?
        /// 每个栏目最多展示多少条，默认 12
        let maxItems: Int?
    }

    /// posterDetail：用详情页 CSS 选择器提取海报地址
    struct PosterDetailConfig: Codable {
        /// 详情页海报元素的 CSS 选择器，如 "img.rounded-2"
        let selector: String
        /// 取值属性，默认 "src"；"style" 时自动解析 url(...) 内容
        let attr: String?
    }
}

/// transforms 数组中的一项：字符串或 { op, ... }
enum TransformSpec: Codable {
    case name(String)
    case object(op: String, params: [String: JSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let name = try? container.decode(String.self) {
            self = .name(name)
            return
        }
        let obj = try container.decode([String: JSONValue].self)
        guard case let .string(op)? = obj["op"] else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "transform object must contain string 'op'"
            )
        }
        var params = obj
        params.removeValue(forKey: "op")
        self = .object(op: op, params: params)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .name(let name):
            try container.encode(name)
        case .object(let op, let params):
            var dict = params
            dict["op"] = .string(op)
            try container.encode(dict)
        }
    }

    var operatorName: String {
        switch self {
        case .name(let n): return n
        case .object(let op, _): return op
        }
    }

    var params: [String: Any] {
        switch self {
        case .name:
            return [:]
        case .object(_, let params):
            return params.mapValues { $0.anyValue }
        }
    }
}

/// 简单 JSON 值，用于解析 transform 参数
enum JSONValue: Codable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let b = try? c.decode(Bool.self) { self = .bool(b); return }
        if let i = try? c.decode(Int.self) { self = .number(Double(i)); return }
        if let d = try? c.decode(Double.self) { self = .number(d); return }
        if let s = try? c.decode(String.self) { self = .string(s); return }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "unsupported JSON value")
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .null: try c.encodeNil()
        }
    }

    var anyValue: Any {
        switch self {
        case .string(let s): return s
        case .number(let n):
            if n.rounded() == n { return Int(n) }
            return n
        case .bool(let b): return b
        case .null: return NSNull()
        }
    }

    var stringValue: String? {
        switch self {
        case .string(let s): return s
        case .number(let n): return String(n)
        case .bool(let b): return b ? "true" : "false"
        case .null: return nil
        }
    }
}
