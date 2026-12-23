import SwiftUI
import UniformTypeIdentifiers

struct SourcesView: View {
    @EnvironmentObject private var sourceStore: SourceStore
    @State private var showImporter = false
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var showAlert = false
    @State private var testingSource: InstalledSource?
    @State private var testQuery = "test"
    @State private var testLog = ""
    @State private var isTesting = false

    var body: some View {
        NavigationStack {
            Group {
                if sourceStore.sources.isEmpty {
                    emptyState
                } else {
                    List {
                        Section {
                            ForEach(sourceStore.sources) { source in
                                sourceRow(source)
                            }
                            .onDelete(perform: delete)
                        } footer: {
                            Text("内置源不可删除（可关闭），左滑可删除自行导入的源；同 id 的 ZIP 再次导入会覆盖更新。")
                                .font(.caption)
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("源管理")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showImporter = true
                    } label: {
                        Label("导入", systemImage: "plus.circle.fill")
                    }
                }
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [UTType(filenameExtension: "zip") ?? .data, .data],
                allowsMultipleSelection: false
            ) { result in
                handleImport(result)
            }
            .alert(alertTitle, isPresented: $showAlert) {
                Button("好", role: .cancel) {}
            } message: {
                Text(alertMessage)
            }
            .sheet(item: $testingSource) { source in
                testSheet(source)
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("暂无站源", systemImage: "square.stack.3d.up.slash")
        } description: {
            Text("导入符合《站源模块规范》的 ZIP 包后即可搜索。")
        } actions: {
            Button {
                showImporter = true
            } label: {
                Label("导入 ZIP", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func sourceRow(_ source: InstalledSource) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(source.manifest.name)
                            .font(.headline)
                        if source.isBuiltin {
                            Text("内置")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(AppTheme.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(AppTheme.accent.opacity(0.12), in: Capsule())
                        }
                    }
                    Text("v\(source.version) · api \(source.api)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(source.manifest.id)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Toggle("启用", isOn: Binding(
                    get: { source.enabled },
                    set: { sourceStore.setEnabled(id: source.manifest.id, enabled: $0) }
                ))
                .labelsHidden()
                .accessibilityLabel(source.enabled ? "已启用" : "已禁用")
            }

            if let author = source.manifest.author, !author.isEmpty {
                Text("作者：\(author)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if let desc = source.manifest.description, !desc.isEmpty {
                Text(desc)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            HStack(spacing: 12) {
                Button {
                    testQuery = "test"
                    testLog = ""
                    testingSource = source
                } label: {
                    Label("测试", systemImage: "play.circle")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)

                Text(source.enabled ? "搜索时将使用" : "已关闭")
                    .font(.caption2)
                    .foregroundStyle(source.enabled ? AppTheme.success : .secondary)
            }
        }
        .padding(.vertical, 6)
    }

    private func testSheet(_ source: InstalledSource) -> some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                TextField("测试关键词", text: $testQuery)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.go)
                    .onSubmit { Task { await runTest(source) } }

                Button {
                    Task { await runTest(source) }
                } label: {
                    if isTesting {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    } else {
                        Text("开始测试")
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isTesting || testQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                ScrollView {
                    Text(testLog.isEmpty ? "测试日志会显示请求与解析结果，便于排查规则问题。" : testLog)
                        .font(.system(.footnote, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(12)
                        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding()
            .navigationTitle(source.manifest.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { testingSource = nil }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("复制日志") {
                        Clipboard.copy(testLog)
                    }
                    .disabled(testLog.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            present("导入失败", error.localizedDescription)
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                let installed = try sourceStore.importZIP(from: url)
                present(
                    "导入成功",
                    "\(installed.manifest.name)\n版本 \(installed.version) · api \(installed.api)"
                )
            } catch let error as EngineError {
                present("导入失败", "\(error.localizedDescription)\n\n\(error.diagnosticDetail)")
            } catch {
                present("导入失败", error.localizedDescription)
            }
        }
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            let id = sourceStore.sources[index].manifest.id
            try? sourceStore.remove(id: id)
        }
    }

    private func runTest(_ source: InstalledSource) async {
        isTesting = true
        let q = testQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        var log = """
        App \(AppConstants.appVersion) · api≤\(AppConstants.maxSupportedAPI)
        source \(source.manifest.id) v\(source.version)
        query \(q)
        hosts \(source.manifest.hosts.joined(separator: ", "))

        """
        do {
            let rule = try sourceStore.rule(for: source)
            log += "rule list.type=\(rule.list.type) item=\(rule.list.item)\n"
            log += "search.url=\(rule.search.url)\n\n"
            let results = await SearchService.shared.search(
                query: q,
                sources: [source],
                rules: [source.manifest.id: rule]
            )
            if let r = results.first {
                if let err = r.error {
                    log += "结果: 失败\n\(err.localizedDescription)\n\(err.diagnosticDetail)\n"
                } else {
                    log += "结果: 成功 \(r.items.count) 条\n"
                    for (i, item) in r.items.prefix(8).enumerated() {
                        log += "—— [\(i)] ——\n"
                        log += "title: \(item.title)\n"
                        log += "size: \(item.size ?? "-") seeders: \(item.seeders.map(String.init) ?? "-")\n"
                        log += "magnet: \(item.magnet ?? "nil")\n"
                    }
                }
            }
        } catch let error as EngineError {
            log += "错误: \(error.localizedDescription)\n\(error.diagnosticDetail)\n"
        } catch {
            log += "错误: \(error.localizedDescription)\n"
        }
        testLog = log
        isTesting = false
    }

    private func present(_ title: String, _ message: String) {
        alertTitle = title
        alertMessage = message
        showAlert = true
    }
}
