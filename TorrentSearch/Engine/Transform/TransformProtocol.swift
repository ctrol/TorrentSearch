import Foundation

struct TransformContext {
    let sourceId: String
    let field: String
    let baseURL: URL?
    let originalValue: String?
}

struct TransformInput {
    var value: String?
}

protocol Transform {
    static var name: String { get }
    init(params: [String: Any]) throws
    func apply(_ input: TransformInput, context: TransformContext) throws -> TransformInput
}

protocol TransformRegistry {
    func resolve(op: String, params: [String: Any]) throws -> Transform
}

final class DefaultTransformRegistry: TransformRegistry {
    static let shared = DefaultTransformRegistry()

    private var factories: [String: ([String: Any]) throws -> Transform] = [:]

    private init() {
        register(TrimTransform.self)
        register(URLDecodeTransform.self)
        register(URLEncodeTransform.self)
        register(Base64DecodeTransform.self)
        register(Base64EncodeTransform.self)
        register(ToAbsoluteTransform.self)
        register(ToIntTransform.self)
        register(ToFloatTransform.self)
        register(PrependTransform.self)
        register(AppendTransform.self)
        register(RegexExtractTransform.self)
        register(RegexReplaceTransform.self)
        register(MagnetNormalizeTransform.self)
    }

    func register<T: Transform>(_ type: T.Type) {
        factories[T.name] = { params in try T(params: params) }
    }

    func resolve(op: String, params: [String: Any]) throws -> Transform {
        guard let factory = factories[op] else {
            throw EngineError.unknownTransform(op)
        }
        return try factory(params)
    }

    func makeTransforms(from specs: [TransformSpec]?) throws -> [Transform] {
        guard let specs, !specs.isEmpty else { return [] }
        return try specs.map { spec in
            try resolve(op: spec.operatorName, params: spec.params)
        }
    }
}

enum TransformPipeline {
    static func run(
        transforms: [Transform],
        initialValue: String?,
        context: TransformContext
    ) throws -> String? {
        var current = TransformInput(value: initialValue)
        for transform in transforms {
            do {
                current = try transform.apply(current, context: context)
            } catch let error as EngineError {
                throw error
            } catch {
                throw EngineError.transformFailed(
                    op: type(of: transform).name,
                    field: context.field,
                    sourceId: context.sourceId,
                    underlying: error.localizedDescription
                )
            }
        }
        return current.value
    }
}
