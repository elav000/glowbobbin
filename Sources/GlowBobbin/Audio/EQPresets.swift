import Foundation

/// A named equalizer curve: 10 band gains in dB (order matches
/// `AudioEngine.bandFrequencies`) plus an optional preamp.
struct EQPreset: Equatable {
    let name: String
    let bands: [Double]
    let preamp: Double

    init(name: String, bands: [Double], preamp: Double = 0) {
        self.name = name
        self.bands = bands
        self.preamp = preamp
    }
}

extension EQPreset {
    /// Classic-style built-in presets over the 10 Winamp bands
    /// (60, 170, 310, 600, 1k, 3k, 6k, 12k, 14k, 16k Hz).
    static let builtIns: [EQPreset] = [
        EQPreset(name: "Flat",         bands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        EQPreset(name: "Rock",         bands: [8, 5, 3, 1, -1, -1, 2, 4, 5, 6]),
        EQPreset(name: "Pop",          bands: [-1, 2, 4, 5, 4, 1, -1, -1, -1, -1]),
        EQPreset(name: "Jazz",         bands: [4, 3, 1, 2, -1, -1, 0, 1, 3, 4]),
        EQPreset(name: "Classical",    bands: [5, 4, 3, 2, -1, -1, -1, 2, 3, 4]),
        EQPreset(name: "Dance",        bands: [7, 6, 2, 0, 0, -3, -4, -4, 1, 3]),
        EQPreset(name: "Bass Boost",   bands: [9, 8, 7, 5, 2, 0, 0, 0, 0, 0]),
        EQPreset(name: "Treble Boost", bands: [0, 0, 0, 0, 0, 2, 5, 7, 8, 9]),
        EQPreset(name: "Vocal",        bands: [-2, -1, 1, 3, 5, 5, 4, 2, 0, -1]),
        EQPreset(name: "Loudness",     bands: [7, 5, 0, 0, -2, 0, -1, -4, 5, 7]),
    ]
}
