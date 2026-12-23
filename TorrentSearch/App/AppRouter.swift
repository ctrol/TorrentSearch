import Foundation

/// 首页与搜索页之间的轻量路由：点击海报跳转搜索页并自动搜索
struct SearchRequest: Equatable {
    let query: String
    let token: UUID
}

final class AppRouter: ObservableObject {
    /// 非空 query 时自动触发搜索；空 query 仅切换到搜索页
    @Published var searchRequest: SearchRequest?

    func requestSearch(query: String) {
        searchRequest = SearchRequest(query: query, token: UUID())
    }
}
