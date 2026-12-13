import Foundation

/// Persists the equalizer state and user presets to `UserDefaults`.
enum EQStore {
    /// Injectable for tests; production uses the standard defaults.
    static var defaults: UserDefaults = .standard

    private static let stateKey = "glowbobbin.eq.state"
    private static let presetsKey = "glowbobbin.eq.userPresets"

    struct State: Codable {
        var enabled: Bool
        var auto: Bool
        var preamp: Double
        var bands: [Double]
    }

    // MARK: Current state

    static func loadState() -> State? {
        guard let data = EQStore.defaults.data(forKey: stateKey),
              let state = try? JSONDecoder().decode(State.self, from: data),
              state.bands.count == 10 else { return nil }
        return state
    }

    static func saveState(_ state: State) {
        if let data = try? JSONEncoder().encode(state) {
            EQStore.defaults.set(data, forKey: stateKey)
        }
    }

    // MARK: User presets (name -> 10 band gains)

    static func loadUserPresets() -> [EQPreset] {
        guard let data = EQStore.defaults.data(forKey: presetsKey),
              let dict = try? JSONDecoder().decode([String: [Double]].self, from: data) else { return [] }
        return dict
            .filter { $0.value.count == 10 }
            .map { EQPreset(name: $0.key, bands: $0.value) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func saveUserPreset(name: String, bands: [Double]) {
        var dict = rawUserPresets()
        dict[name] = bands
        persist(dict)
    }

    static func deleteUserPreset(name: String) {
        var dict = rawUserPresets()
        dict.removeValue(forKey: name)
        persist(dict)
    }

    private static func rawUserPresets() -> [String: [Double]] {
        guard let data = EQStore.defaults.data(forKey: presetsKey),
              let dict = try? JSONDecoder().decode([String: [Double]].self, from: data) else { return [:] }
        return dict
    }

    private static func persist(_ dict: [String: [Double]]) {
        if let data = try? JSONEncoder().encode(dict) {
            EQStore.defaults.set(data, forKey: presetsKey)
        }
    }
}
