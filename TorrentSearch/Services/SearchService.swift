import Foundation

struct SourceSearchResult {
    let sourceId: String
    let sourceName: String
    let items: [TorrentItem]
    let error: EngineError?
}

/// 编排多源并发搜索
actor SearchService {
    static let shared = SearchService()

    private let client = SourceHTTPClient.shared
    private let handshake = AuthHandshake.shared

    func search(
        query: String,
        sources: [InstalledSource],
        rules: [String: SourceRule],
        page: Int = 1
    ) async -> [SourceSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        return await withTaskGroup(of: SourceSearchResult.self) { group in
            for source in sources {
                guard let rule = rules[source.manifest.id] else { continue }
                group.addTask {
                    await self.searchOne(
                        query: trimmed,
                        page: page,
                        source: source,
                        rule: rule
                    )
                }
            }
            var results: [SourceSearchResult] = []
            for await r in group {
                results.append(r)
            }
            return results
        }
    }

    private func searchOne(
        query: String,
        page: Int,
        source: InstalledSource,
        rule: SourceRule
    ) async -> SourceSearchResult {
        let encodedQuery = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        let pageStart = rule.search.pageStart ?? 1
        let pageNum = max(pageStart, page)
        let urlString = rule.search.url
            .replacingOccurrences(of: "{query}", with: encodedQuery)
            .replacingOccurrences(of: "{page}", with: String(pageNum))

        do {
            let apitwo = rule.api >= 2
            let method = apitwo ? (rule.search.method ?? "GET") : "GET"
            let body = apitwo ? rule.search.body?
                .replacingOccurrences(of: "{query}", with: encodedQuery)
                .replacingOccurrences(of: "{page}", with: String(pageNum)) : nil
            let response = try await requestForRule(
                method: method,
                urlString: urlString,
                body: body,
                rule: rule,
                source: source
            )
            let cards = try ListParser.parse(
                data: response.data,
                baseURL: response.url,
                rule: rule,
                sourceId: source.manifest.id,
                sourceName: source.manifest.name,
                encodingName: rule.search.encoding
            )
            let items: [TorrentItem]
            if let detail = rule.detail, detail.enabled == true, let detailList = detail.list {
                let expanded = await expandDetails(
                    cards,
                    detail: detail,
                    detailList: detailList,
                    rule: rule,
                    source: source
                )
                // 详情/磁力解析全部失败时仍保留影片卡片，避免整页显示「0 条结果」
                items = expanded.isEmpty ? cards : expanded
            } else {
                items = cards
            }
            return SourceSearchResult(
                sourceId: source.manifest.id,
                sourceName: source.manifest.name,
                items: items,
                error: nil
            )
        } catch let error as EngineError {
            return SourceSearchResult(
                sourceId: source.manifest.id,
                sourceName: source.manifest.name,
                items: [],
                error: error
            )
        } catch {
            return SourceSearchResult(
                sourceId: source.manifest.id,
                sourceName: source.manifest.name,
                items: [],
                error: .sslError(detail: error.localizedDescription)
            )
        }
    }

    /// api=1 走原 GET 路径；api=2 走带握手的会话路径
    private func requestForRule(
        method: String,
        urlString: String,
        body: String?,
        rule: SourceRule,
        source: InstalledSource
    ) async throws -> SourceHTTPClient.Response {
        if rule.api >= 2 {
            return try await handshake.request(
                method: method,
                urlString: urlString,
                headers: rule.search.headers,
                body: body,
                contentType: rule.search.contentType,
                rule: rule,
                source: source
            )
        }
        return try await client.get(
            urlString: urlString,
            headers: rule.search.headers,
            allowedHosts: source.manifest.hosts,
            sourceId: source.manifest.id
        )
    }

    /// 按详情页规则展开搜索结果，分批并发避免触发站点限流；单个详情失败不影响其他结果
    private func expandDetails(
        _ cards: [TorrentItem],
        detail: SourceRule.DetailConfig,
        detailList: SourceRule.ListConfig,
        rule: SourceRule,
        source: InstalledSource
    ) async -> [TorrentItem] {
        let targetCards = Array(cards.filter { $0.detailUrl != nil }.prefix(max(1, detail.maxItems ?? 12)))
        guard !targetCards.isEmpty else { return [] }

        let batchSize = 4
        var all: [TorrentItem] = []
        for start in stride(from: 0, to: targetCards.count, by: batchSize) {
            let batch = targetCards[start..<min(start + batchSize, targetCards.count)]
            let parsed = await withTaskGroup(of: [TorrentItem].self) { group in
                for card in batch {
                    guard let detailURL = card.detailUrl else { continue }
                    group.addTask {
                        do {
                            let response = try await self.requestForRule(
                                method: "GET",
                                urlString: detailURL,
                                body: nil,
                                rule: rule,
                                source: source
                            )
                            var items = try ListParser.parseList(
                                data: response.data,
                                baseURL: response.url,
                                listRule: detailList,
                                encodingName: detail.encoding ?? rule.search.encoding,
                                sourceId: source.manifest.id,
                                sourceName: source.manifest.name,
                                titlePrefix: detail.titlePrefix == false ? nil : card.title,
                                magnetResolve: detail.magnetResolve
                            )
                            // api=2 可选：磁力中转页第三跳解析（App 1.4.0+）
                            if let resolve = detail.magnetResolve {
                                items = await self.resolveMagnets(
                                    items,
                                    resolve: resolve,
                                    encodingName: detail.encoding ?? rule.search.encoding,
                                    rule: rule,
                                    source: source
                                )
                            }
                            return items
                        } catch {
                            return []
                        }
                    }
                }
                var collected: [TorrentItem] = []
                for await items in group {
                    collected.append(contentsOf: items)
                }
                return collected
            }
            all.append(contentsOf: parsed)
        }
        return all
    }

    /// magnetResolve 第三跳：逐条抓取中转页并提取磁力；分批并发（4）+ 缓存，失败不阻塞其他条目
    private func resolveMagnets(
        _ items: [TorrentItem],
        resolve: SourceRule.MagnetResolveConfig,
        encodingName: String?,
        rule: SourceRule,
        source: InstalledSource
    ) async -> [TorrentItem] {
        let maxItems = min(max(1, resolve.maxItems ?? 8), 50)
        var urls: [String] = []
        for item in items where (item.magnet ?? "").isEmpty {
            guard let url = item.resolveUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !url.isEmpty, !urls.contains(url) else { continue }
            urls.append(url)
            if urls.count >= maxItems { break }
        }
        guard !urls.isEmpty else { return items }

        var magnets: [String: String] = [:]
        var pending: [String] = []
        for url in urls {
            if let cached = await MagnetResolveCache.shared.get(url) {
                magnets[url] = cached
            } else {
                pending.append(url)
            }
        }

        let batchSize = 4
        for start in stride(from: 0, to: pending.count, by: batchSize) {
            let batch = pending[start..<min(start + batchSize, pending.count)]
            await withTaskGroup(of: (String, String?).self) { group in
                for url in batch {
                    group.addTask {
                        do {
                            let response = try await self.requestForRule(
                                method: "GET",
                                urlString: url,
                                body: nil,
                                rule: rule,
                                source: source
                            )
                            let text = try ListParser.decode(response.data, encodingName: encodingName)
                            let finalURL = response.url.absoluteString
                            // 中转页可能直接 302 到 magnet:，此时响应体为空，需从最终 URL 取磁力
                            let magnet = MagnetResolver.extractMagnet(from: text, config: resolve)
                                ?? (finalURL.lowercased().hasPrefix("magnet:") ? finalURL : nil)
                            guard let magnet else { return (url, nil) }
                            await MagnetResolveCache.shared.set(url, magnet: magnet)
                            return (url, magnet)
                        } catch {
                            return (url, nil)
                        }
                    }
                }
                for await (url, magnet) in group {
                    if let magnet { magnets[url] = magnet }
                }
            }
        }

        return items.map { item in
            guard (item.magnet ?? "").isEmpty,
                  let url = item.resolveUrl,
                  let magnet = magnets[url] else { return item }
            var copy = item
            copy.magnet = magnet
            return copy
        }
    }
}
