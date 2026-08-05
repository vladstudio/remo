import Foundation

struct NavigationState: Codable {
    var favorites: [RemoteLocation] = []
    var recents: [RemoteLocation] = []
    var lastLocations: [String: [String]] = [:]
}

enum NavigationPersistence {
    private static let key = "navigationState"

    static func load() -> NavigationState {
        guard let data = UserDefaults.standard.data(forKey: key),
              let state = try? JSONDecoder().decode(NavigationState.self, from: data)
        else { return NavigationState() }
        return state
    }

    static func save(_ state: NavigationState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}
