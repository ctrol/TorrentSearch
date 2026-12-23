import Foundation

// MARK: - Helpers

private func stringParam(_ params: [String: Any], _ key: String) throws -> String {
    guard let v = params[key] else {
        throw EngineError.invalidTransformParams(op: "?", reason: "missing \(key)")
    }
    if let s = v as? String { return s }
    if let n = v as? NSNumber { return n.stringValue }
    throw EngineError.invalidTransformParams(op: "?", reason: "\(key) must be string")
}

// MARK: - trim

struct TrimTransform: Transform {
    static let name = "trim"
    init(params: [String: Any]) throws {}
    func apply(_ input: TransformInput, context: TransformContext) throws -> TransformInput {
        TransformInput(value: input.value?.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

// MARK: - urlDecode / urlEncode

struct URLDecodeTransform: Transform {
    static let name = "urlDecode"
    init(params: [String: Any]) throws {}
    func apply(_ input: TransformInput, context: TransformContext) throws -> TransformInput {
        guard let v = input.value else { return input }
        let decoded = v.removingPercentEncoding ?? v
        return TransformInput(value: decoded)
    }
}

struct URLEncodeTransform: Transform {
    static let name = "urlEncode"
    init(params: [String: Any]) throws {}
    func apply(_ input: TransformInput, context: TransformContext) throws -> TransformInput {
        guard let v = input.value else { return input }
        let allowed = CharacterSet.urlQueryAllowed
        return TransformInput(value: v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v)
    }
}

// MARK: - base64

struct Base64DecodeTransform: Transform {
    static let name = "base64Decode"
    init(params: [String: Any]) throws {}
    func apply(_ input: TransformInput, context: TransformContext) throws -> TransformInput {
        guard let v = input.value, !v.isEmpty else { return input }
        guard let data = Data(base64Encoded: v) else {
            throw EngineError.transformFailed(
                op: Self.name,
                field: context.field,
                sourceId: context.sourceId,
                underlying: "invalid base64"
            )
        }
        return TransformInput(value: String(data: data, encoding: .utf8))
    }
}

struct Base64EncodeTransform: Transform {
    static let name = "base64Encode"
    init(params: [String: Any]) throws {}
    func apply(_ input: TransformInput, context: TransformContext) throws -> TransformInput {
        guard let v = input.value, let data = v.data(using: .utf8) else { return input }
        return TransformInput(value: data.base64EncodedString())
    }
}

// MARK: - toAbsolute

struct ToAbsoluteTransform: Transform {
    static let name = "toAbsolute"
    init(params: [String: Any]) throws {}
    func apply(_ input: TransformInput, context: TransformContext) throws -> TransformInput {
        guard let v = input.value, !v.isEmpty else { return input }
        if v.lowercased().hasPrefix("http://") || v.lowercased().hasPrefix("https://") {
            return input
        }
        guard let base = context.baseURL else {
            throw EngineError.missingBaseURL(field: context.field)
        }
        if let url = URL(string: v, relativeTo: base)?.absoluteURL {
            return TransformInput(value: url.absoluteString)
        }
        return input
    }
}

// MARK: - toInt / toFloat

struct ToIntTransform: Transform {
    static let name = "toInt"
    init(params: [String: Any]) throws {}
    func apply(_ input: TransformInput, context: TransformContext) throws -> TransformInput {
        guard let v = input.value else { return input }
        let digits = v.filter { $0.isNumber || $0 == "-" }
        if let n = Int(digits) {
            return TransformInput(value: String(n))
        }
        // 提取第一个整数
        let pattern = #"-?\d+"#
        if let range = v.range(of: pattern, options: .regularExpression),
           let n = Int(v[range]) {
            return TransformInput(value: String(n))
        }
        return TransformInput(value: nil)
    }
}

struct ToFloatTransform: Transform {
    static let name = "toFloat"
    init(params: [String: Any]) throws {}
    func apply(_ input: TransformInput, context: TransformContext) throws -> TransformInput {
        guard let v = input.value else { return input }
        let pattern = #"-?\d+(\.\d+)?"#
        if let range = v.range(of: pattern, options: .regularExpression) {
            return TransformInput(value: String(v[range]))
        }
        return TransformInput(value: nil)
    }
}

// MARK: - prepend / append

struct PrependTransform: Transform {
    static let name = "prepend"
    private let value: String
    init(params: [String: Any]) throws {
        self.value = try stringParam(params, "value")
    }
    func apply(_ input: TransformInput, context: TransformContext) throws -> TransformInput {
        guard let v = input.value else { return TransformInput(value: value) }
        return TransformInput(value: value + v)
    }
}

struct AppendTransform: Transform {
    static let name = "append"
    private let value: String
    init(params: [String: Any]) throws {
        self.value = try stringParam(params, "value")
    }
    func apply(_ input: TransformInput, context: TransformContext) throws -> TransformInput {
        guard let v = input.value else { return TransformInput(value: value) }
        return TransformInput(value: v + value)
    }
}

// MARK: - regexExtract / regexReplace

struct RegexExtractTransform: Transform {
    static let name = "regexExtract"
    private let pattern: String
    private let group: Int

    init(params: [String: Any]) throws {
        self.pattern = try stringParam(params, "pattern")
        if let g = params["group"] as? Int {
            self.group = g
        } else if let g = params["group"] as? NSNumber {
            self.group = g.intValue
        } else {
            self.group = 1
        }
    }

    func apply(_ input: TransformInput, context: TransformContext) throws -> TransformInput {
        guard let v = input.value else { return input }
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            throw EngineError.invalidTransformParams(op: Self.name, reason: "invalid pattern")
        }
        let range = NSRange(v.startIndex..., in: v)
        guard let match = regex.firstMatch(in: v, options: [], range: range) else {
            return TransformInput(value: nil)
        }
        let idx = group
        guard idx >= 0, idx <= match.numberOfRanges,
              let r = Range(match.range(at: idx), in: v) else {
            return TransformInput(value: nil)
        }
        return TransformInput(value: String(v[r]))
    }
}

struct RegexReplaceTransform: Transform {
    static let name = "regexReplace"
    private let pattern: String
    private let replacement: String

    init(params: [String: Any]) throws {
        self.pattern = try stringParam(params, "pattern")
        self.replacement = try stringParam(params, "replacement")
    }

    func apply(_ input: TransformInput, context: TransformContext) throws -> TransformInput {
        guard let v = input.value else { return input }
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            throw EngineError.invalidTransformParams(op: Self.name, reason: "invalid pattern")
        }
        let range = NSRange(v.startIndex..., in: v)
        let result = regex.stringByReplacingMatches(
            in: v,
            options: [],
            range: range,
            withTemplate: replacement
        )
        return TransformInput(value: result)
    }
}

// MARK: - magnetNormalize

struct MagnetNormalizeTransform: Transform {
    static let name = "magnetNormalize"
    init(params: [String: Any]) throws {}
    func apply(_ input: TransformInput, context: TransformContext) throws -> TransformInput {
        guard var v = input.value?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else {
            return TransformInput(value: nil)
        }
        // 若只有 hash，补全前缀
        let hashOnly = #"^[a-fA-F0-9]{40}$|^[a-zA-Z2-7]{32}$"#
        if v.range(of: hashOnly, options: .regularExpression) != nil {
            v = "magnet:?xt=urn:btih:" + v
        }
        // 统一小写 scheme
        if v.lowercased().hasPrefix("magnet:") && !v.hasPrefix("magnet:") {
            if let idx = v.firstIndex(of: ":") {
                v = "magnet" + v[idx...]
            }
        }
        return TransformInput(value: v)
    }
}
