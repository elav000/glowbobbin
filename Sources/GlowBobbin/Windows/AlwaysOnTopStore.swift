import Foundation

enum AlwaysOnTopStore {
    static var defaults: UserDefaults = .standard
    private static let key = "glowbobbin.windows.alwaysOnTop"

    static var isEnabled: Bool {
        get { defaults.bool(forKey: key) }
        set { defaults.set(newValue, forKey: key) }
    }
}
