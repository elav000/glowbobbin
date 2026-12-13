import Foundation

enum DoubleSizeStore {
    static var defaults: UserDefaults = .standard
    private static let key = "glowbobbin.windows.doubleSize"

    static var isEnabled: Bool {
        get { defaults.bool(forKey: key) }
        set { defaults.set(newValue, forKey: key) }
    }
}
