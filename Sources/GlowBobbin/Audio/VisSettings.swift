import Foundation

enum VisualizationMode: String, CaseIterable, Codable {
    case spectrum, oscilloscope, off

    var label: String {
        switch self {
        case .spectrum: return "Spectrum Analyzer"
        case .oscilloscope: return "Oscilloscope"
        case .off: return "Off"
        }
    }

    var next: VisualizationMode {
        switch self {
        case .spectrum: return .oscilloscope
        case .oscilloscope: return .off
        case .off: return .spectrum
        }
    }
}

/// Winamp's analyzer falloff speeds. The raw numbers are Winamp's own: bar
/// falloff in 1/16 of a pixel per frame (3, 6, 12, 16, 32) and peak gravity
/// multipliers (1.05, 1.1, 1.2, 1.4, 1.6). See Webamp's `VisPainter.ts`.
enum FalloffSpeed: String, CaseIterable, Codable {
    case slower, slow, moderate, fast, faster

    var label: String {
        rawValue.prefix(1).uppercased() + rawValue.dropFirst()
    }

    /// Bar falloff per frame, normalized to 0...1 bar height.
    var barStep: Float {
        let winamp: Float
        switch self {
        case .slower:   winamp = 3
        case .slow:     winamp = 6
        case .moderate: winamp = 12      // Winamp's stock setting
        case .fast:     winamp = 16
        case .faster:   winamp = 32
        }
        return winamp / 16 / PeakEnvelope.analyzerHeight
    }

    /// Peak cap gravity: the per-frame velocity multiplier.
    var peakGravity: Float {
        switch self {
        case .slower:   return 1.05
        case .slow:     return 1.1   // Winamp's stock setting
        case .moderate: return 1.2
        case .fast:     return 1.4
        case .faster:   return 1.6
        }
    }
}

/// Runtime-tweakable visualizer knobs, exposed in the Visualization menu.
struct VisSettings: Codable, Equatable {
    /// Both default to a fresh Winamp install: bar falloff 12, peak gravity 1.1.
    var barFalloff: FalloffSpeed = .moderate
    var peakFalloff: FalloffSpeed = .slow
    var showPeaks = true
    var mode: VisualizationMode = .spectrum

    private enum CodingKeys: String, CodingKey { case barFalloff, peakFalloff, showPeaks, mode }

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        barFalloff = try values.decodeIfPresent(FalloffSpeed.self, forKey: .barFalloff) ?? .moderate
        peakFalloff = try values.decodeIfPresent(FalloffSpeed.self, forKey: .peakFalloff) ?? .slow
        showPeaks = try values.decodeIfPresent(Bool.self, forKey: .showPeaks) ?? true
        mode = try values.decodeIfPresent(VisualizationMode.self, forKey: .mode) ?? .spectrum
    }
}

/// Persists `VisSettings`; `defaults` is injectable so tests stay hermetic
/// (same pattern as EQStore / SkinStore / PlaylistSizeStore).
enum VisSettingsStore {
    static var defaults: UserDefaults = .standard
    private static let key = "glowbobbin.vis.settings"

    static func load() -> VisSettings {
        guard let data = defaults.data(forKey: key),
              let settings = try? JSONDecoder().decode(VisSettings.self, from: data) else {
            return VisSettings()
        }
        return settings
    }

    static func save(_ settings: VisSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: key)
        }
    }
}
