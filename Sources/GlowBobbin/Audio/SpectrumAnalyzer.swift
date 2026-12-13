import Accelerate
import AVFoundation

/// Computes a log-spaced magnitude spectrum from tapped PCM audio using a real
/// FFT (Accelerate/vDSP). The realtime audio tap only appends samples to a ring
/// buffer (`write`); the UI drives `computeFrame` at display rate, so the bars
/// update smoothly regardless of the tap's buffer size. Bars use fast-attack /
/// fast-decay smoothing; peak caps jump up, hang, then accelerate away (see
/// `PeakEnvelope`).
final class SpectrumAnalyzer {
    let bandCount: Int
    private let fftSize = 1024
    private let halfSize = 512
    private let log2n: vDSP_Length
    private let fftSetup: FFTSetup
    private var window: [Float]

    // Ring buffer written by the audio tap, read by computeFrame.
    private let ringCapacity = 8192
    private var ring: [Float]
    private var writeIndex = 0
    private let ringLock = NSLock()

    // Display state, only touched on the main thread.
    private var displayBands: [Float]
    private var displayWaveform = [Float](repeating: 0, count: 76)
    private var peakEnvelopes: [PeakEnvelope]

    private let bandBins: [(Int, Int)]

    /// Runtime-tweakable falloff speeds (Visualization menu).
    var settings = VisSettings() {
        didSet {
            for i in peakEnvelopes.indices { peakEnvelopes[i].gravity = settings.peakFalloff.peakGravity }
        }
    }

    init(bandCount: Int = 19, sampleRate: Double = 44100) {
        self.bandCount = bandCount
        self.log2n = vDSP_Length(log2(Float(fftSize)))
        self.fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        self.window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
        self.ring = [Float](repeating: 0, count: ringCapacity)
        self.displayBands = [Float](repeating: 0, count: bandCount)
        self.peakEnvelopes = [PeakEnvelope](repeating: PeakEnvelope(), count: bandCount)

        let binHz = sampleRate / Double(fftSize)
        let minHz = 40.0, maxHz = 16000.0
        var bins: [(Int, Int)] = []
        for i in 0..<bandCount {
            let lo = minHz * pow(maxHz / minHz, Double(i) / Double(bandCount))
            let hi = minHz * pow(maxHz / minHz, Double(i + 1) / Double(bandCount))
            let loBin = max(1, Int(lo / binHz))
            let hiBin = max(loBin + 1, min(halfSize, Int(hi / binHz)))
            bins.append((loBin, hiBin))
        }
        self.bandBins = bins
    }

    deinit { vDSP_destroy_fftsetup(fftSetup) }

    // MARK: Realtime tap

    /// Append mono-mixed samples from the audio thread.
    ///
    /// This runs on the realtime render thread, which must **never block**.
    /// `try()` means a frame is dropped rather than waiting on the UI thread's
    /// read — if the main thread is starved (a library scan will do it) while
    /// holding the lock, blocking here misses the render deadline and the audio
    /// audibly cuts out. A skipped visualizer frame is invisible; a missed
    /// audio deadline is not.
    func write(_ buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData else { return }
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return }
        let channels = Int(buffer.format.channelCount)

        guard ringLock.try() else { return }
        var index = writeIndex
        for i in 0..<frames {
            var sum: Float = 0
            for c in 0..<channels { sum += channelData[c][i] }
            ring[index] = sum / Float(channels)
            index += 1
            if index == ringCapacity { index = 0 }
        }
        writeIndex = index
        ringLock.unlock()
    }

    /// Test-only: hold the ring lock so the realtime `write` path can be
    /// exercised under contention.
    func debugHoldRingLock(_ body: () -> Void) {
        ringLock.lock()
        body()
        ringLock.unlock()
    }

    // MARK: UI-rate frame

    func levels() -> [Float] { displayBands }
    func waveform() -> [Float] { displayWaveform }
    func peaks() -> [Float] {
        settings.showPeaks ? peakEnvelopes.map { $0.value } : []
    }

    func reset() {
        ringLock.lock()
        for i in ring.indices { ring[i] = 0 }
        writeIndex = 0
        ringLock.unlock()
        for i in displayBands.indices { displayBands[i] = 0; peakEnvelopes[i].reset() }
        for i in displayWaveform.indices { displayWaveform[i] = 0 }
    }

    /// Recompute band levels from the most recent samples. Call on the main
    /// thread at display rate.
    func computeFrame() {
        var samples = [Float](repeating: 0, count: fftSize)
        ringLock.lock()
        var index = (writeIndex - fftSize + ringCapacity) % ringCapacity
        for i in 0..<fftSize {
            samples[i] = ring[index]
            index += 1
            if index == ringCapacity { index = 0 }
        }
        ringLock.unlock()

        // Keep the same chronological PCM snapshot used by the FFT. The view
        // can paint an oscilloscope without taking the audio ring lock again.
        let step = max(1, fftSize / displayWaveform.count)
        let start = fftSize - step * displayWaveform.count
        for i in displayWaveform.indices {
            displayWaveform[i] = max(-1, min(1, samples[start + i * step]))
        }

        vDSP_vmul(samples, 1, window, 1, &samples, 1, vDSP_Length(fftSize))

        var real = [Float](repeating: 0, count: halfSize)
        var imag = [Float](repeating: 0, count: halfSize)
        var magnitudes = [Float](repeating: 0, count: halfSize)

        real.withUnsafeMutableBufferPointer { realPtr in
            imag.withUnsafeMutableBufferPointer { imagPtr in
                var split = DSPSplitComplex(realp: realPtr.baseAddress!, imagp: imagPtr.baseAddress!)
                samples.withUnsafeBytes { raw in
                    let complex = raw.bindMemory(to: DSPComplex.self)
                    vDSP_ctoz(complex.baseAddress!, 2, &split, 1, vDSP_Length(halfSize))
                }
                vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &magnitudes, 1, vDSP_Length(halfSize))
            }
        }

        var count = Int32(halfSize)
        vvsqrtf(&magnitudes, magnitudes, &count)

        for (i, range) in bandBins.enumerated() {
            var peak: Float = 0
            for bin in range.0..<range.1 { peak = max(peak, magnitudes[bin]) }
            let normalized = peak / Float(fftSize) * 2
            let scaled = min(1, max(0, log10(1 + normalized * 90) / log10(91)))

            // Bar: instant attack, then Winamp's linear falloff.
            displayBands[i] = max(scaled, displayBands[i] - settings.barFalloff.barStep)
            // Peak cap: snap up to the bar, hang, then accelerate away.
            peakEnvelopes[i].update(bar: displayBands[i])
        }
    }
}
