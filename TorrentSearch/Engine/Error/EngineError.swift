import Foundation

/// 引擎统一错误，便于 UI 展示与复制诊断信息
enum EngineError: LocalizedError {
    // 模块加载
    case zipInvalid(reason: String)
    case missingManifest
    case missingRuleFile(path: String)
    case invalidManifest(reason: String)
    case invalidModuleId(String)
    case unsupportedAPI(moduleAPI: Int, appAPI: Int)
    case appVersionTooLow(required: String, current: String)
    case hostNotAllowed(host: String, sourceId: String)

    // 网络
    case notHTTPS(url: String)
    case invalidURL(String)
    case networkUnavailable
    case timeout(url: String, seconds: TimeInterval)
    case httpStatus(code: Int, url: String)
    case sslError(detail: String)
    case webFetchFailed(reason: String)

    // 解析
    case parseNoItems(sourceId: String, detail: String)
    case fieldExtractFailed(sourceId: String, field: String, detail: String)
    case jsonPathNotFound(path: String, sourceId: String)
    case encodingFailed(encoding: String)

    // Transform
    case unknownTransform(String)
    case invalidTransformParams(op: String, reason: String)
    case transformFailed(op: String, field: String, sourceId: String, underlying: String)
    case missingBaseURL(field: String)

    // 握手与登录（api=2）
    case authUnsupported(type: String)
    case authInvalid(reason: String)
    case powFailed(reason: String)
    case authLimitExceeded(reason: String)
    case loginRequired(sourceId: String)
    case loginFailed(reason: String)

    // 业务
    case noEnabledSources
    case cancelled

    var errorDescription: String? {
        switch self {
        case .zipInvalid(let r): return "无法打开模块包：\(r)"
        case .missingManifest: return "模块缺少 manifest.json"
        case .missingRuleFile(let p): return "模块缺少规则文件：\(p)"
        case .invalidManifest(let r): return "清单无效：\(r)"
        case .invalidModuleId(let id): return "模块 id 不合法：\(id)"
        case .unsupportedAPI(let m, let a): return "此模块需要更新版 App（模块 api=\(m)，当前支持 \(a)）"
        case .appVersionTooLow(let req, let cur): return "当前 App 版本过低（需要 ≥\(req)，当前 \(cur)）"
        case .hostNotAllowed(let h, _): return "请求域名不在允许列表：\(h)"
        case .notHTTPS(let u): return "仅允许 HTTPS 请求"
        case .invalidURL(let u): return "无效 URL"
        case .networkUnavailable: return "网络不可用"
        case .timeout: return "请求超时"
        case .httpStatus(let c, _): return "服务器返回错误（HTTP \(c)）"
        case .sslError: return "安全连接失败"
        case .webFetchFailed(let r): return "浏览器抓取失败：\(r)"
        case .parseNoItems: return "未解析到任何结果"
        case .fieldExtractFailed(_, let f, _): return "字段提取失败：\(f)"
        case .jsonPathNotFound(let p, _): return "数据路径不存在：\(p)"
        case .encodingFailed: return "内容解码失败"
        case .unknownTransform(let op): return "未知变换：\(op)"
        case .invalidTransformParams(let op, let r): return "变换参数错误（\(op)）：\(r)"
        case .transformFailed(let op, let f, _, _): return "数据处理失败（\(op) / \(f)）"
        case .missingBaseURL: return "无法将相对链接转为绝对链接"
        case .authUnsupported(let t): return "此模块要求的握手方式不受支持：\(t)"
        case .authInvalid(let r): return "模块握手配置无效：\(r)"
        case .powFailed(let r): return "站点验证求解失败：\(r)"
        case .authLimitExceeded(let r): return "站点验证重试失败：\(r)"
        case .loginRequired: return "该源需要登录，请在「源管理」中点击「登录」"
        case .loginFailed(let r): return "登录状态保存失败：\(r)"
        case .noEnabledSources: return "请先在「源管理」中启用至少一个源"
        case .cancelled: return "已取消"
        }
    }

    /// 可复制的诊断详情
    var diagnosticDetail: String {
        switch self {
        case .zipInvalid(let r): return "zipInvalid: \(r)"
        case .missingManifest: return "missingManifest"
        case .missingRuleFile(let p): return "missingRuleFile path=\(p)"
        case .invalidManifest(let r): return "invalidManifest: \(r)"
        case .invalidModuleId(let id): return "invalidModuleId id=\(id)"
        case .unsupportedAPI(let m, let a): return "unsupportedAPI module=\(m) app=\(a)"
        case .appVersionTooLow(let req, let cur): return "appVersionTooLow required=\(req) current=\(cur)"
        case .hostNotAllowed(let h, let s): return "hostNotAllowed host=\(h) sourceId=\(s)"
        case .notHTTPS(let u): return "notHTTPS url=\(u)"
        case .invalidURL(let u): return "invalidURL \(u)"
        case .networkUnavailable: return "networkUnavailable"
        case .timeout(let u, let s): return "timeout url=\(u) seconds=\(s)"
        case .httpStatus(let c, let u): return "httpStatus code=\(c) url=\(u)"
        case .sslError(let d): return "sslError \(d)"
        case .webFetchFailed(let r): return "webFetchFailed \(r)"
        case .parseNoItems(let s, let d): return "parseNoItems sourceId=\(s) \(d)"
        case .fieldExtractFailed(let s, let f, let d): return "fieldExtractFailed sourceId=\(s) field=\(f) \(d)"
        case .jsonPathNotFound(let p, let s): return "jsonPathNotFound path=\(p) sourceId=\(s)"
        case .encodingFailed(let e): return "encodingFailed encoding=\(e)"
        case .unknownTransform(let op): return "unknownTransform op=\(op)"
        case .invalidTransformParams(let op, let r): return "invalidTransformParams op=\(op) \(r)"
        case .transformFailed(let op, let f, let s, let u): return "transformFailed op=\(op) field=\(f) sourceId=\(s) underlying=\(u)"
        case .missingBaseURL(let f): return "missingBaseURL field=\(f)"
        case .authUnsupported(let t): return "authUnsupported type=\(t)"
        case .authInvalid(let r): return "authInvalid \(r)"
        case .powFailed(let r): return "powFailed \(r)"
        case .authLimitExceeded(let r): return "authLimitExceeded \(r)"
        case .loginRequired(let s): return "loginRequired sourceId=\(s)"
        case .loginFailed(let r): return "loginFailed \(r)"
        case .noEnabledSources: return "noEnabledSources"
        case .cancelled: return "cancelled"
        }
    }
}
