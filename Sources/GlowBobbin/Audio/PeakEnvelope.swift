/// Winamp's analyzer peak cap.
///
/// The cap snaps up to the bar, then falls under *gravity* rather than at a
/// constant rate: the velocity starts tiny — so the cap appears to hang at the
/// top — and multiplies each frame, so it accelerates away. Winamp stores the
/// peak in 1/256ths of a pixel over the 16px analyzer and uses an initial
/// velocity of 3 with a 1.1 per-frame multiplier; both are expressed here in
/// normalized 0...1 bar height.
struct PeakEnvelope {
    static let analyzerHeight: Float = 16          // classic vis area is 76x16
    static let initialVelocity: Float = 3.0 / 256.0 / analyzerHeight

    /// Per-frame velocity multiplier; tweakable at runtime from the
    /// Visualization menu (see `FalloffSpeed.peakGravity`).
    var gravity: Float = FalloffSpeed.moderate.peakGravity
    private(set) var value: Float = 0
    private(set) var velocity: Float = PeakEnvelope.initialVelocity

    /// Advance one display frame against the current bar level. A bar at or
    /// above the cap re-arms it, which is what makes every fresh hit hang again.
    mutating func update(bar: Float) {
        if bar >= value {
            value = bar
            velocity = PeakEnvelope.initialVelocity
        } else {
            value = max(bar, value - velocity)
            velocity *= gravity
        }
    }

    mutating func reset() {
        value = 0
        velocity = PeakEnvelope.initialVelocity
    }
}
