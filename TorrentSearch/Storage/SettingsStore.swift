import Foundation

@MainActor
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    @Published var saveSearchHistory: Bool {
        didSet { defaults.set(saveSearchHistory, forKey: Keys.saveHistory) }
    }

    @Published var searchHistory: [String] {
        didSet { defaults.set(searchHistory, forKey: Keys.history) }
    }

    private enum Keys {
        static let saveHistory = "settings_save_search_history"
        static let history = "settings_search_history"
    }

    private let defaults = UserDefaults.standard
    private let maxHistory = 50

    private init() {
        if defaults.object(forKey: Keys.saveHistory) == nil {
            saveSearchHistory = true
        } else {
            saveSearchHistory = defaults.bool(forKey: Keys.saveHistory)
        }
        searchHistory = defaults.stringArray(forKey: Keys.history) ?? []
    }

    func addHistory(_ query: String) {
        guard saveSearchHistory else { return }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        var list = searchHistory.filter { $0.caseInsensitiveCompare(q) != .orderedSame }
        list.insert(q, at: 0)
        if list.count > maxHistory {
            list = Array(list.prefix(maxHistory))
        }
        searchHistory = list
    }

    func clearHistory() {
        searchHistory = []
    }
}
