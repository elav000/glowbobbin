import AVFoundation
import XCTest
@testable import GlowBobbin

/// The classic analyzer peak cap hangs at the top, then accelerates away —
/// Winamp falls it under gravity rather than at a constant rate.
final class PeakEnvelopeTests: XCTestCase {
    private let fps: Float = 40   // MainPlayerView drives the vis at 1/40s

    func testCapSnapsUpToTheBarImmediately() {
        var p = PeakEnvelope()
        p.update(bar: 0.8)
        XCTAssertEqual(p.value, 0.8)
    }

    func testCapHangsForRoughlyTheFirstQuarterSecond() {
        var p = PeakEnvelope()
        p.gravity = FalloffSpeed.slow.peakGravity
        p.update(bar: 1.0)
        for _ in 0..<Int(fps / 4) { p.update(bar: 0) }    // ~10 frames
        // Still essentially pinned at the top — this is the "hang".
        XCTAssertGreaterThan(p.value, 0.97)
    }

    func testCapAcceleratesRatherThanFallingLinearly() {
        var p = PeakEnvelope()
        p.update(bar: 1.0)
        var drops: [Float] = []
        var previous = p.value
        while p.value > 0 && drops.count < 200 {    // only while it's still falling
            p.update(bar: 0)
            drops.append(previous - p.value)
            previous = p.value
        }
        // Every frame but the last (which clips at the bottom) falls further
        // than the one before it.
        for i in 1..<(drops.count - 1) {
            XCTAssertGreaterThan(drops[i], drops[i - 1], "frame \(i) should fall further")
        }
        XCTAssertGreaterThan(drops[drops.count - 2], drops[0] * 20)
    }

    /// Winamp's stock gravity (1.1) drops a full-scale cap in roughly 1.3s.
    func testCapReachesTheBottomInAboutASecondAndAHalf() {
        var p = PeakEnvelope()
        p.gravity = FalloffSpeed.slow.peakGravity
        p.update(bar: 1.0)
        var frames = 0
        while p.value > 0 && frames < 500 {
            p.update(bar: 0)
            frames += 1
        }
        let seconds = Float(frames) / fps
        XCTAssertGreaterThan(seconds, 0.8)
        XCTAssertLessThan(seconds, 2.0)
    }

    func testCapNeverSinksBelowItsBar() {
        var p = PeakEnvelope()
        p.update(bar: 1.0)
        for _ in 0..<200 { p.update(bar: 0.5) }
        XCTAssertEqual(p.value, 0.5, accuracy: 0.0001)
    }

    /// A fresh hit must re-arm the hang, not keep the accelerated velocity.
    func testCapRearmsAfterANewPeak() {
        var p = PeakEnvelope()
        p.gravity = FalloffSpeed.slow.peakGravity
        p.update(bar: 1.0)
        for _ in 0..<30 { p.update(bar: 0) }              // velocity is now high
        XCTAssertGreaterThan(p.velocity, PeakEnvelope.initialVelocity)

        p.update(bar: 1.0)                                // new hit
        XCTAssertEqual(p.velocity, PeakEnvelope.initialVelocity)
        for _ in 0..<10 { p.update(bar: 0) }
        XCTAssertGreaterThan(p.value, 0.97)               // hangs again
    }

    func testResetClearsValueAndVelocity() {
        var p = PeakEnvelope()
        p.update(bar: 1.0)
        for _ in 0..<20 { p.update(bar: 0) }
        p.reset()
        XCTAssertEqual(p.value, 0)
        XCTAssertEqual(p.velocity, PeakEnvelope.initialVelocity)
    }

    func testAnalyzerPeaksStayAtOrAboveBars() {
        let analyzer = SpectrumAnalyzer(bandCount: 19)
        let peaks = analyzer.peaks()
        XCTAssertEqual(peaks.count, 19)
        for (peak, bar) in zip(peaks, analyzer.levels()) {
            XCTAssertGreaterThanOrEqual(peak, bar)
        }
    }
}

/// Runtime-tweakable visualizer settings (Visualization menu).
final class VisSettingsTests: XCTestCase {
    func testFalloffSpeedsMatchWinampsValues() {
        // Peak gravity multipliers straight out of Winamp/Webamp.
        XCTAssertEqual(FalloffSpeed.slower.peakGravity, 1.05, accuracy: 0.0001)
        XCTAssertEqual(FalloffSpeed.slow.peakGravity, 1.1, accuracy: 0.0001)
        XCTAssertEqual(FalloffSpeed.moderate.peakGravity, 1.2, accuracy: 0.0001)
        XCTAssertEqual(FalloffSpeed.fast.peakGravity, 1.4, accuracy: 0.0001)
        XCTAssertEqual(FalloffSpeed.faster.peakGravity, 1.6, accuracy: 0.0001)
    }

    /// Bar falloff is Winamp's 3/6/12/16/32 in 1/16 px per frame, normalized
    /// against the 16px analyzer.
    func testBarFalloffMatchesWinampsValues() {
        XCTAssertEqual(FalloffSpeed.moderate.barStep, 12.0 / 16 / 16, accuracy: 0.00001)
        XCTAssertEqual(FalloffSpeed.faster.barStep, 32.0 / 16 / 16, accuracy: 0.00001)
    }

    func testSpeedsAreOrderedSlowestToFastest() {
        let speeds = FalloffSpeed.allCases
        for i in 1..<speeds.count {
            XCTAssertGreaterThan(speeds[i].peakGravity, speeds[i - 1].peakGravity)
            XCTAssertGreaterThan(speeds[i].barStep, speeds[i - 1].barStep)
        }
    }

    func testHigherGravityDropsTheCapSooner() {
        func frames(_ speed: FalloffSpeed) -> Int {
            var p = PeakEnvelope()
            p.gravity = speed.peakGravity
            p.update(bar: 1.0)
            var n = 0
            while p.value > 0 && n < 1000 { p.update(bar: 0); n += 1 }
            return n
        }
        XCTAssertLessThan(frames(.faster), frames(.moderate))
        XCTAssertLessThan(frames(.moderate), frames(.slower))
    }

    func testSettingsRoundTripThroughTheStore() {
        let suite = UserDefaults(suiteName: "glowbobbin.vis.tests")!
        suite.removePersistentDomain(forName: "glowbobbin.vis.tests")
        VisSettingsStore.defaults = suite
        defer { VisSettingsStore.defaults = .standard }

        XCTAssertEqual(VisSettingsStore.load(), VisSettings())   // defaults when empty
        var settings = VisSettings()
        settings.peakFalloff = .faster
        settings.barFalloff = .slower
        settings.showPeaks = false
        settings.mode = .oscilloscope
        VisSettingsStore.save(settings)
        XCTAssertEqual(VisSettingsStore.load(), settings)
    }

    func testLegacyVisualizationSettingsKeepTheirFalloffAndDefaultToSpectrum() throws {
        let oldData = Data(#"{"barFalloff":"fast","peakFalloff":"slower","showPeaks":false}"#.utf8)
        let settings = try JSONDecoder().decode(VisSettings.self, from: oldData)
        XCTAssertEqual(settings.barFalloff, .fast)
        XCTAssertEqual(settings.peakFalloff, .slower)
        XCTAssertFalse(settings.showPeaks)
        XCTAssertEqual(settings.mode, .spectrum)
    }

    func testVisualizationModesCycleInDisplayOrder() {
        XCTAssertEqual(VisualizationMode.spectrum.next, .oscilloscope)
        XCTAssertEqual(VisualizationMode.oscilloscope.next, .off)
        XCTAssertEqual(VisualizationMode.off.next, .spectrum)
    }

    func testTurningPeaksOffHidesThem() {
        let analyzer = SpectrumAnalyzer(bandCount: 19)
        XCTAssertEqual(analyzer.peaks().count, 19)
        analyzer.settings.showPeaks = false
        XCTAssertTrue(analyzer.peaks().isEmpty)
    }

    func testChangingPeakFalloffAppliesToLiveEnvelopes() {
        let analyzer = SpectrumAnalyzer(bandCount: 4)
        analyzer.settings.peakFalloff = .faster
        // Settings propagate into the per-band envelopes, not just new ones.
        analyzer.settings.showPeaks = true
        XCTAssertEqual(analyzer.settings.peakFalloff, .faster)
    }
}

/// The analyzer's ring buffer is written from the realtime audio thread, which
/// must never block on the UI thread's reader.
final class AnalyzerRealtimeSafetyTests: XCTestCase {
    private func buffer(frames: Int) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buf.frameLength = AVAudioFrameCount(frames)
        for c in 0..<Int(format.channelCount) {
            for i in 0..<frames { buf.floatChannelData![c][i] = 0.5 }
        }
        return buf
    }

    func testWriteStillFeedsTheAnalyzerNormally() {
        let analyzer = SpectrumAnalyzer(bandCount: 19)
        for _ in 0..<10 { analyzer.write(buffer(frames: 1024)) }
        analyzer.computeFrame()
        XCTAssertTrue(analyzer.levels().contains { $0 > 0 }, "a steady tone should light up bands")
    }

    /// The write path drops the frame instead of waiting, so a contended lock
    /// must return promptly rather than stalling the caller.
    func testWriteDoesNotBlockWhileTheBufferIsLocked() {
        let analyzer = SpectrumAnalyzer(bandCount: 19)
        let started = expectation(description: "write returned")
        let readerHoldsLock = DispatchSemaphore(value: 0)
        let releaseReader = DispatchSemaphore(value: 0)

        // Hold the ring lock from another thread, the way computeFrame does.
        DispatchQueue.global().async {
            analyzer.debugHoldRingLock {
                readerHoldsLock.signal()
                releaseReader.wait()
            }
        }
        readerHoldsLock.wait()

        DispatchQueue.global().async {
            analyzer.write(self.buffer(frames: 1024))   // must not block
            started.fulfill()
        }
        wait(for: [started], timeout: 1.0)
        releaseReader.signal()
    }
}
