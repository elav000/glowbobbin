import Foundation

enum TimeDisplayMode: String {
    case elapsed, remaining

    func seconds(elapsed: TimeInterval, duration: TimeInterval) -> Int {
        guard self == .remaining, duration > 0 else { return max(0, Int(elapsed)) }
        return max(0, Int(ceil(duration - elapsed)))
    }

    func text(elapsed: TimeInterval, duration: TimeInterval) -> String {
        let value = seconds(elapsed: elapsed, duration: duration)
        let sign = self == .remaining && duration > 0 ? "-" : ""
        return String(format: "%@%d:%02d", sign, value / 60, value % 60)
    }
}

enum TimeDisplayStore {
    static var defaults: UserDefaults = .standard
    private static let key = "glowbobbin.timeDisplay.mode"

    static func load() -> TimeDisplayMode {
        TimeDisplayMode(rawValue: defaults.string(forKey: key) ?? "") ?? .elapsed
    }

    static func save(_ mode: TimeDisplayMode) {
        defaults.set(mode.rawValue, forKey: key)
    }
}
