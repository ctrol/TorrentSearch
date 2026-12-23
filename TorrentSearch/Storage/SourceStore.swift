import Foundation

/// 已安装源的持久化（UserDefaults + 文件目录）
@MainActor
final class SourceStore: ObservableObject {
    static let shared = SourceStore()

    @Published private(set) var sources: [InstalledSource] = []

    private let key = "installed_sources_v1"
    private let loader = SourceModuleLoader()
    private let defaults = UserDefaults.standard

    private init() {
        load()
    }

    var enabledSources: [InstalledSource] {
        sources.filter(\.enabled)
    }

    func load() {
        var saved: [InstalledSource] = []
        if let data = defaults.data(forKey: key) {
            saved = (try? JSONDecoder().decode([InstalledSource].self, from: data)) ?? []
        }
        // 内置源随 App 更新，仅沿用用户保存的启用状态
        let enabledByID = Dictionary(
            saved.map { ($0.manifest.id, $0.enabled) },
            uniquingKeysWith: { _, latest in latest }
        )
        let builtins: [InstalledSource] = loader.loadBuiltinSources().map { source in
            var copy = source
            copy.enabled = enabledByID[source.manifest.id] ?? true
            return copy
        }
        let custom = saved.filter { !$0.isBuiltin }
        sources = (custom + builtins).sorted {
            $0.manifest.name.localizedCompare($1.manifest.name) == .orderedAscending
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(sources) {
            defaults.set(data, forKey: key)
        }
    }

    @discardableResult
    func importZIP(from url: URL) throws -> InstalledSource {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }

        let (manifest, dirName) = try loader.importZIP(from: url)
        let now = Date()

        if let idx = sources.firstIndex(where: { $0.manifest.id == manifest.id }) {
            sources[idx].manifest = manifest
            sources[idx].directoryName = dirName
            sources[idx].updatedAt = now
            // 保持 enabled 状态
        } else {
            let installed = InstalledSource(
                manifest: manifest,
                enabled: true,
                directoryName: dirName,
                installedAt: now,
                updatedAt: now
            )
            sources.append(installed)
        }
        sources.sort { $0.manifest.name.localizedCompare($1.manifest.name) == .orderedAscending }
        persist()
        return sources.first { $0.manifest.id == manifest.id }!
    }

    func setEnabled(id: String, enabled: Bool) {
        guard let idx = sources.firstIndex(where: { $0.manifest.id == id }) else { return }
        sources[idx].enabled = enabled
        persist()
    }

    func remove(id: String) throws {
        guard let source = sources.first(where: { $0.manifest.id == id }), !source.isBuiltin else { return }
        try loader.removeModuleDirectory(id: id)
        sources.removeAll { $0.manifest.id == id }
        persist()
    }

    func rule(for source: InstalledSource) throws -> SourceRule {
        try loader.loadRule(for: source)
    }
}
