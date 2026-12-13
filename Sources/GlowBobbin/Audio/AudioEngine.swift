import AVFoundation

/// File playback through an `AVAudioEngine` graph so a 10-band `AVAudioUnitEQ`
/// can shape the signal:  playerNode -> eqNode -> mainMixer.
///
/// Reimplements the transport surface the rest of the app relies on
/// (play/pause/stop/seek/time/duration/volume/finished) on top of
/// `AVAudioPlayerNode`, which — unlike `AVAudioPlayer` — has no built-in clock,
/// so position is derived from the node's render time plus a seek offset.
final class AudioEngine {
    struct PreparedFile {
        fileprivate let file: AVAudioFile
        fileprivate let format: AVAudioFormat
        fileprivate let sampleRate: Double
        fileprivate let length: AVAudioFramePosition
        fileprivate let bitrateKbps: Int
    }

    typealias FileOpener = (URL) throws -> AVAudioFile

    /// Classic Winamp graphic-EQ center frequencies (Hz).
    static let bandFrequencies: [Double] = [60, 170, 310, 600, 1000, 3000, 6000, 12000, 14000, 16000]

    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let eqNode = AVAudioUnitEQ(numberOfBands: 10)
    private let analyzer = SpectrumAnalyzer()
    private var tickTimer: Timer?
    private let openQueue: DispatchQueue
    private let openFile: FileOpener

    private var audioFile: AVAudioFile?
    private var streamDecoder: JellyfinStreamDecoder?
    private var streamRequest: URLRequest?
    private var streamDuration: TimeInterval = 0
    private var streamPendingFrames: AVAudioFramePosition = 0
    private var streamEnded = false
    private var streamSeeking = false
    private var streamFailure: Error?
    private var streamStartUptime: TimeInterval = 0
    private var streamMaxBufferedSeconds: Double = 0
    private let streamBufferSpace = DispatchSemaphore(value: 0)
    private var fileSampleRate: Double = 0
    private var fileLength: AVAudioFramePosition = 0

    /// Current track's sample rate in kHz and approximate bitrate in kbps
    /// (0 when nothing is loaded).
    private(set) var currentSampleRateKHz = 0
    private(set) var currentBitrateKbps = 0

    /// Absolute frame the current schedule starts at (updated on seek).
    private var seekFrame: AVAudioFramePosition = 0
    /// Frozen position while paused/stopped (node render time isn't reliable then).
    private var frozenFrame: AVAudioFramePosition = 0
    /// Invalidates stale scheduling completion handlers on stop/seek/load.
    private var scheduleGeneration = 0

    /// 0.0 ... 1.0
    var volume: Float = 0.8 {
        didSet { engine.mainMixerNode.outputVolume = volume }
    }

    /// -1.0 (full left) ... +1.0 (full right)
    var balance: Float = 0 {
        didSet { playerNode.pan = max(-1, min(1, balance)) }
    }

    var onTick: (() -> Void)?
    var onTrackFinished: (() -> Void)?
    var onStateChange: (() -> Void)?

    private(set) var isPlaying = false

    init(openQueue: DispatchQueue = DispatchQueue(label: "com.glowbobbin.audio-file-open",
                                                  qos: .userInitiated),
         openFile: @escaping FileOpener = { try AVAudioFile(forReading: $0) }) {
        self.openQueue = openQueue
        self.openFile = openFile
        engine.attach(playerNode)
        engine.attach(eqNode)
        configureBands()
        let standard = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)
        engine.connect(playerNode, to: eqNode, format: standard)
        engine.connect(eqNode, to: engine.mainMixerNode, format: standard)
        engine.mainMixerNode.outputVolume = volume
        installAnalyzerTap()
    }

    /// The post-EQ/post-mix signal feeds the spectrum analyzer.
    private func installAnalyzerTap() {
        let mixer = engine.mainMixerNode
        mixer.removeTap(onBus: 0)
        mixer.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            self?.analyzer.write(buffer)
        }
    }

    /// Recompute the spectrum from the latest samples (call at display rate).
    func tickVisualizer() { analyzer.computeFrame() }

    /// Runtime-tweakable analyzer falloff (Visualization menu).
    var visSettings: VisSettings {
        get { analyzer.settings }
        set { analyzer.settings = newValue }
    }

    /// Latest spectrum band levels (each 0...1) for the visualizer.
    func spectrumLevels() -> [Float] { analyzer.levels() }
    /// Latest per-band peak-cap positions (each 0...1).
    func spectrumPeaks() -> [Float] { analyzer.peaks() }
    func waveformSamples() -> [Float] { analyzer.waveform() }

    /// Debug: push a synthetic multi-tone frame into the analyzer so the
    /// visualizer can be rendered offscreen without live playback.
    func debugFeedTones(_ frequencies: [Double]) {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024) else { return }
        buffer.frameLength = 1024
        let data = buffer.floatChannelData![0]
        for i in 0..<1024 {
            var sample: Float = 0
            for f in frequencies { sample += Float(sin(2 * Double.pi * f * Double(i) / 44100)) }
            data[i] = sample / Float(max(1, frequencies.count))
        }
        analyzer.write(buffer)
        for _ in 0..<8 { analyzer.computeFrame() }
    }

    private func configureBands() {
        for (i, frequency) in AudioEngine.bandFrequencies.enumerated() {
            let band = eqNode.bands[i]
            band.filterType = .parametric
            band.frequency = Float(frequency)
            band.bandwidth = 1.0        // octaves
            band.gain = 0
            band.bypass = false
        }
        eqNode.globalGain = 0
    }

    // MARK: Position

    var duration: TimeInterval {
        fileSampleRate > 0 ? Double(fileLength) / fileSampleRate : 0
    }

    var currentTime: TimeInterval {
        guard fileSampleRate > 0 else { return 0 }
        let frame = isPlaying ? renderFrame() : frozenFrame
        return Double(max(0, min(frame, fileLength))) / fileSampleRate
    }

    private func renderFrame() -> AVAudioFramePosition {
        guard let nodeTime = playerNode.lastRenderTime,
              let playerTime = playerNode.playerTime(forNodeTime: nodeTime) else {
            return frozenFrame
        }
        return seekFrame + playerTime.sampleTime
    }

    // MARK: Transport

    /// Open and inspect a file without blocking AppKit. A dedicated serial
    /// queue keeps stalled network mounts out of Swift's cooperative task pool.
    func prepareLoad(url: URL, completion: @escaping (Result<PreparedFile, Error>) -> Void) {
        openQueue.async { [openFile] in
            let result = Result {
                let file = try openFile(url)
                let sampleRate = file.processingFormat.sampleRate
                let length = file.length
                let duration = sampleRate > 0 ? Double(length) / sampleRate : 0
                return PreparedFile(
                    file: file,
                    format: file.processingFormat,
                    sampleRate: sampleRate,
                    length: length,
                    bitrateKbps: AudioEngine.estimateBitrate(url: url, duration: duration))
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// Load a file and (optionally) begin playback. Returns duration on success.
    @discardableResult
    func load(url: URL, autoplay: Bool) -> TimeInterval? {
        do {
            let file = try openFile(url)
            let sampleRate = file.processingFormat.sampleRate
            let length = file.length
            let duration = sampleRate > 0 ? Double(length) / sampleRate : 0
            return load(
                prepared: PreparedFile(
                    file: file,
                    format: file.processingFormat,
                    sampleRate: sampleRate,
                    length: length,
                    bitrateKbps: AudioEngine.estimateBitrate(url: url, duration: duration)),
                autoplay: autoplay)
        } catch {
            clearAfterLoadFailure()
            NSLog("AudioEngine: failed to load \(url.lastPathComponent): \(error)")
            return nil
        }
    }

    /// Install a file that was opened by `prepareLoad`.
    @discardableResult
    func load(prepared: PreparedFile, autoplay: Bool) -> TimeInterval {
        streamDecoder?.cancel()
        streamDecoder = nil
        streamRequest = nil
        stopTimer()
        scheduleGeneration += 1
        playerNode.stop()
        if engine.isRunning { engine.stop() }

        audioFile = prepared.file
        fileSampleRate = prepared.sampleRate
        fileLength = prepared.length
        seekFrame = 0
        frozenFrame = 0
        currentSampleRateKHz = Int((fileSampleRate / 1000).rounded())
        currentBitrateKbps = prepared.bitrateKbps

        // Reconnect the whole chain with the file's format so every node
        // agrees; AVAudioPlayerNode renders in the file's processing format.
        engine.connect(playerNode, to: eqNode, format: prepared.format)
        engine.connect(eqNode, to: engine.mainMixerNode, format: prepared.format)

        scheduleFromSeekFrame()
        if autoplay { play() } else { setPlaying(false) }
        return duration
    }

    private func clearAfterLoadFailure() {
        streamDecoder?.cancel()
        streamDecoder = nil
        audioFile = nil
        fileSampleRate = 0
        fileLength = 0
        currentSampleRateKHz = 0
        currentBitrateKbps = 0
        setPlaying(false)
    }

    /// Begin decoding an authenticated HTTP response while it arrives. The
    /// decoder never sees the render thread; it hands PCM buffers to this node.
    func startStream(request: URLRequest, duration: TimeInterval, autoplay: Bool,
                     onReady: (() -> Void)? = nil,
                     onError: ((Error) -> Void)? = nil) {
        beginReplacement()
        streamRequest = request
        streamDuration = duration
        streamStartUptime = ProcessInfo.processInfo.systemUptime
        let decoder = JellyfinStreamDecoder(request: request)
        streamDecoder = decoder
        var didBecomeReady = false
        decoder.onFormat = { [weak self, weak decoder] format in
            DispatchQueue.main.async {
                guard let self, self.streamDecoder === decoder else { return }
                self.fileSampleRate = format.sampleRate
                self.fileLength = AVAudioFramePosition(duration * format.sampleRate)
                self.currentSampleRateKHz = Int((format.sampleRate / 1000).rounded())
                self.currentBitrateKbps = 0
                self.engine.connect(self.playerNode, to: self.eqNode, format: format)
                self.engine.connect(self.eqNode, to: self.engine.mainMixerNode, format: format)
            }
        }
        decoder.onPCM = { [weak self, weak decoder] buffer in
            guard let self else { return }
            // A hard PCM queue limit also bounds a single large URLSession
            // chunk. Waiting here is safe: this is the network delegate queue.
            while true {
                let hasSpace = DispatchQueue.main.sync {
                    self.streamDecoder !== decoder || self.streamSeeking ||
                    self.streamPendingFrames < AVAudioFramePosition(8 * max(1, self.fileSampleRate))
                }
                if hasSpace { break }
                _ = self.streamBufferSpace.wait(timeout: .now() + 0.1)
            }
            DispatchQueue.main.sync {
                guard self.streamDecoder === decoder,
                      !self.streamSeeking else { return }
                self.enqueueStreamBuffer(buffer, generation: self.scheduleGeneration)
                if !didBecomeReady {
                    didBecomeReady = true
                    let latency = ProcessInfo.processInfo.systemUptime - self.streamStartUptime
                    AppLog.write("jellyfin", String(format: "stream ready in %.2fs at %.0f Hz",
                                                     latency, self.fileSampleRate))
                    onReady?()
                }
                if autoplay && !self.isPlaying { self.play() }
            }
        }
        decoder.onEnd = { [weak self, weak decoder] error in
            DispatchQueue.main.async {
                guard let self, self.streamDecoder === decoder else { return }
                self.streamEnded = true
                self.streamFailure = error
                if let error { onError?(error) }
                if !didBecomeReady && error != nil { self.setPlaying(false) }
                self.finishStreamIfDrained()
            }
        }
        do { try decoder.start() }
        catch { onError?(error) }
    }

    private func enqueueStreamBuffer(_ buffer: AVAudioPCMBuffer, generation: Int) {
        let frames = AVAudioFramePosition(buffer.frameLength)
        streamPendingFrames += frames
        playerNode.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.streamBufferSpace.signal()
                guard generation == self.scheduleGeneration else { return }
                self.streamPendingFrames = max(0, self.streamPendingFrames - frames)
                self.finishStreamIfDrained()
            }
        }
        let queuedSeconds = Double(streamPendingFrames) / max(1, fileSampleRate)
        streamMaxBufferedSeconds = max(streamMaxBufferedSeconds, queuedSeconds)
    }

    private func finishStreamIfDrained() {
        guard streamEnded, streamPendingFrames == 0, streamDecoder != nil else { return }
        if let decoder = streamDecoder {
            AppLog.write("jellyfin", String(format: "stream ended: %.2fs elapsed, %.1fs max buffer, %lld bytes, %d retries",
                                             ProcessInfo.processInfo.systemUptime - streamStartUptime,
                                             streamMaxBufferedSeconds,
                                             decoder.receivedBytes, decoder.stallCount))
        }
        frozenFrame = fileLength
        streamDecoder?.cancel()
        streamDecoder = nil
        setPlaying(false)
        stopTimer()
        if streamFailure == nil { onTrackFinished?() }
    }

    /// Approximate average bitrate (kbps) from file size and duration — exact
    /// for CBR, close enough for the LCD readout otherwise.
    private static func estimateBitrate(url: URL, duration: TimeInterval) -> Int {
        guard duration > 0,
              let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int,
              size > 0 else { return 0 }
        return Int((Double(size) * 8 / duration / 1000).rounded())
    }

    func play() {
        if streamDecoder == nil, let request = streamRequest {
            startStream(request: request, duration: streamDuration, autoplay: true)
            return
        }
        guard audioFile != nil || streamDecoder != nil else { return }
        // Restart from the top if the previous segment already played out.
        if fileLength > 0 && frozenFrame >= fileLength {
            scheduleGeneration += 1
            playerNode.stop()
            seekFrame = 0
            frozenFrame = 0
            scheduleFromSeekFrame()
        }
        guard startEngine() else { return }
        playerNode.play()
        setPlaying(true)
        startTimer()
    }

    func pause() {
        frozenFrame = renderFrame()
        playerNode.pause()
        setPlaying(false)
        stopTimer()
    }

    func togglePlayPause() {
        guard audioFile != nil || streamDecoder != nil || streamRequest != nil else { return }
        if isPlaying { pause() } else { play() }
    }

    func stop() {
        streamDecoder?.cancel()
        streamDecoder = nil
        streamPendingFrames = 0
        streamEnded = false
        streamSeeking = false
        streamFailure = nil
        streamMaxBufferedSeconds = 0
        streamBufferSpace.signal()
        scheduleGeneration += 1
        playerNode.stop()
        seekFrame = 0
        frozenFrame = 0
        setPlaying(false)
        stopTimer()
        analyzer.reset()
        // Re-arm the buffer so a subsequent play() starts from the top.
        if audioFile != nil { scheduleFromSeekFrame() }
        onTick?()
    }

    /// Stop and forget the current file before a replacement is opened.
    /// Unlike `stop()`, this must not re-arm the old file on a network share.
    func beginReplacement() {
        streamDecoder?.cancel()
        streamDecoder = nil
        streamRequest = nil
        streamDuration = 0
        streamPendingFrames = 0
        streamEnded = false
        streamSeeking = false
        streamFailure = nil
        streamMaxBufferedSeconds = 0
        streamBufferSpace.signal()
        scheduleGeneration += 1
        playerNode.stop()
        if engine.isRunning { engine.stop() }
        stopTimer()
        audioFile = nil
        fileSampleRate = 0
        fileLength = 0
        seekFrame = 0
        frozenFrame = 0
        currentSampleRateKHz = 0
        currentBitrateKbps = 0
        setPlaying(false)
        analyzer.reset()
        onTick?()
    }

    func seek(toFraction fraction: Double) {
        if let decoder = streamDecoder {
            let wasPlaying = isPlaying
            let target = max(0, min(0.99, fraction))
            streamSeeking = true
            streamBufferSpace.signal()
            scheduleGeneration += 1
            playerNode.stop()
            streamPendingFrames = 0
            seekFrame = AVAudioFramePosition(target * Double(fileLength))
            frozenFrame = seekFrame
            setPlaying(false)
            decoder.seek(to: target, duration: duration) { [weak self, weak decoder] succeeded in
                guard let self, self.streamDecoder === decoder else { return }
                self.streamSeeking = false
                if succeeded && wasPlaying { self.play() }
                self.onTick?()
            }
            return
        }
        guard audioFile != nil, fileLength > 0 else { return }
        let wasPlaying = isPlaying
        let target = AVAudioFramePosition(max(0, min(1, fraction)) * Double(fileLength))

        scheduleGeneration += 1
        playerNode.stop()
        seekFrame = min(target, fileLength - 1)
        frozenFrame = seekFrame
        scheduleFromSeekFrame()
        if wasPlaying { play() } else { setPlaying(false) }
        onTick?()
    }

    // MARK: EQ control

    var eqEnabled: Bool = true {
        didSet { eqNode.bypass = !eqEnabled }
    }

    /// Preamp in dB (clamped to ±12).
    func setPreamp(dB: Double) {
        eqNode.globalGain = Float(max(-12, min(12, dB)))
    }

    /// Set a band gain in dB (clamped to ±12).
    func setBandGain(_ index: Int, dB: Double) {
        guard eqNode.bands.indices.contains(index) else { return }
        eqNode.bands[index].gain = Float(max(-12, min(12, dB)))
    }

    // MARK: Internals

    private func scheduleFromSeekFrame() {
        guard let file = audioFile else { return }
        let remaining = fileLength - seekFrame
        guard remaining > 0 else { return }
        scheduleGeneration += 1
        let generation = scheduleGeneration
        playerNode.scheduleSegment(file, startingFrame: seekFrame,
                                   frameCount: AVAudioFrameCount(remaining),
                                   at: nil) { [weak self] in
            DispatchQueue.main.async {
                guard let self, generation == self.scheduleGeneration else { return }
                self.handleNaturalFinish()
            }
        }
    }

    private func handleNaturalFinish() {
        frozenFrame = fileLength
        setPlaying(false)
        stopTimer()
        onTrackFinished?()
    }

    @discardableResult
    private func startEngine() -> Bool {
        guard !engine.isRunning else { return true }
        do {
            engine.prepare()
            try engine.start()
            return true
        } catch {
            NSLog("AudioEngine: failed to start engine: \(error)")
            return false
        }
    }

    private func setPlaying(_ value: Bool) {
        if isPlaying != value {
            isPlaying = value
            onStateChange?()
        }
    }

    private func startTimer() {
        stopTimer()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.onTick?()
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func stopTimer() {
        tickTimer?.invalidate()
        tickTimer = nil
    }
}
