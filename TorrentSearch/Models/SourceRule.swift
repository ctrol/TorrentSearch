import Foundation

/// 搜索规则（rule.json）
struct SourceRule: Codable {
    let api: Int
    let search: SearchConfig
    let list: ListConfig
    let detail: DetailConfig?

    struct SearchConfig: Codable {
        let method: String?
        let url: String
        let headers: [String: String]?
        let encoding: String?
        let pageStart: Int?
        /// 可选：需要 Cookie 握手/反爬预请求时配置
        let handshake: HandshakeConfig?
    }

    struct HandshakeConfig: Codable {
        let method: String?
        let url: String
        let headers: [String: String]?
    }

    struct ListConfig: Codable {
        let type: String // "html" | "json"
        let item: String
        let fields: [String: FieldConfig]
    }

    struct FieldConfig: Codable {
        let selector: String?
        let attr: String?
        let path: String?
        let transforms: [TransformSpec]?
    }

    struct DetailConfig: Codable {
        let enabled: Bool?
        /// 详情页结果列表规则（与 list 同结构）
        let list: ListConfig?
        /// 详情页响应编码，缺省沿用 search.encoding
        let encoding: String?
        /// 最多展开多少个详情页，防止请求过多
        let maxItems: Int?
        /// 是否在详情条目标题前拼接搜索结果标题，默认 true
        let titlePrefix: Bool?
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
