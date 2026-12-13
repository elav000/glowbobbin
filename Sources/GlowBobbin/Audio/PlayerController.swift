import AppKit

/// Owns the audio engine and playlist and exposes high-level transport actions
/// plus the derived state the views render. `onUpdate` fires whenever the UI
/// should refresh.
final class PlayerController {
    let engine: AudioEngine
    let playlist = Playlist()
    private let metadataLoader = MetadataLoader()
    private let downloads: JellyfinDownloads

    var shuffle = false
    var repeatAll = true

    // MARK: Equalizer state (dB, -12...+12)

    private(set) var eqEnabled = true
    private(set) var autoEnabled = false
    /// Effective preamp applied to the engine (auto value when AUTO is on).
    private(set) var preamp: Double = 0
    /// Preamp chosen by the user; used when AUTO is off.
    private var manualPreamp: Double = 0
    private(set) var bandGains = [Double](repeating: 0, count: 10)

    var bandFrequencies: [Double] { AudioEngine.bandFrequencies }
    var builtInPresets: [EQPreset] { EQPreset.builtIns }
    var userPresets: [EQPreset] { EQStore.loadUserPresets() }

    /// Auto-preamp counteracts the largest positive band boost to avoid
    /// clipping (never boosts).
    private var autoPreamp: Double { -max(0, bandGains.max() ?? 0) }

    /// Fired on any state change that affects the UI (tick, track change, etc.).
    var onUpdate: (() -> Void)?

    private var loadedDuration: TimeInterval = 0
    private var loadGeneration = 0
    private var wantsPlayback = false
    private var failedLoadIndices = Set<Int>()
    private var failedLoadGeneration: Int?
    private(set) var isLoading = false

    init(engine: AudioEngine = AudioEngine(), downloads: JellyfinDownloads = .shared) {
        self.downloads = downloads
        self.engine = engine
        engine.onTick = { [weak self] in self?.onUpdate?() }
        engine.onStateChange = { [weak self] in self?.onUpdate?() }
        engine.onTrackFinished = { [weak self] in self?.trackFinished() }
        playlist.onChange = { [weak self] in self?.onUpdate?() }
        restoreEQ()
    }

    // MARK: Derived state

    var isPlaying: Bool { engine.isPlaying }
    var hasTrack: Bool { playlist.currentTrack != nil }
    /// Latest spectrum-analyzer band levels (each 0...1).
    var spectrum: [Float] { engine.spectrumLevels() }
    /// Latest spectrum peak-cap positions (each 0...1).
    var spectrumPeaks: [Float] { engine.spectrumPeaks() }
    var waveform: [Float] { engine.waveformSamples() }
    var visualizationMode: VisualizationMode { engine.visSettings.mode }
    /// Current track sample rate (kHz) and approximate bitrate (kbps).
    var sampleRateKHz: Int { engine.currentSampleRateKHz }
    var bitrateKbps: Int { engine.currentBitrateKbps }

    /// Advance the spectrum analyzer one display frame.
    func tickVisualizer() { engine.tickVisualizer() }
    var currentTime: TimeInterval { engine.currentTime }
    /// Prefer the engine's measured duration; fall back to the current track's
    /// tag duration so the seek bar still tracks when the engine couldn't
    /// determine length (e.g. some files read over an SMB share).
    var duration: TimeInterval {
        loadedDuration > 0 ? loadedDuration : (playlist.currentTrack?.duration ?? 0)
    }
    var volume: Float { engine.volume }
    /// -1.0 (left) ... +1.0 (right); 0 is centered.
    var balance: Double { Double(engine.balance) }

    var seekFraction: Double {
        let d = duration
        return d > 0 ? min(1, engine.currentTime / d) : 0
    }

    var displayTitle: String {
        guard let track = playlist.currentTrack else { return "GlowBobbin \u{2013} no track loaded" }
        let index = (playlist.currentIndex ?? 0) + 1
        let title = "\(index). \(track.displayTitle)"
        return isLoading ? "Opening\u{2026} \(title)" : title
    }

    // MARK: Transport

    func playIndex(_ index: Int) {
        failedLoadIndices.removeAll()
        playlist.setCurrent(index)
        loadCurrent(autoplay: true)
    }

    func loadCurrent(autoplay: Bool) {
        guard let track = playlist.currentTrack else { return }
        loadGeneration += 1
        let generation = loadGeneration
        failedLoadGeneration = nil
        wantsPlayback = autoplay
        isLoading = true
        loadedDuration = 0
        engine.beginReplacement()
        onUpdate?()
        let downloadedURL = downloads.localURL(for: track.reference)
        if case .jellyfin(let sourceID, let itemID) = track.reference, downloadedURL == nil {
            loadJellyfin(track: track, sourceID: sourceID, itemID: itemID,
                         generation: generation)
            return
        }
        guard let url = downloadedURL ?? track.url else { return }
        if let metadata = downloads.metadata(for: track.reference) {
            track.applyMetadata(artist: metadata.artist, title: metadata.title, duration: metadata.duration)
        }
        engine.prepareLoad(url: url) { [weak self, weak track] result in
            guard let self, let track,
                  generation == self.loadGeneration,
                  self.playlist.currentTrack === track else { return }
            self.isLoading = false
            switch result {
            case .success(let prepared):
                self.loadedDuration = self.engine.load(
                    prepared: prepared,
                    autoplay: self.wantsPlayback)
                self.failedLoadIndices.removeAll()
                if track.duration == nil { track.duration = self.loadedDuration }
            case .failure(let error):
                if case .jellyfin(let source, let item) = track.reference, downloadedURL != nil {
                    try? self.downloads.remove(track.reference)
                    self.loadJellyfin(track: track, sourceID: source, itemID: item, generation: generation)
                    return
                }
                self.playbackFailed("failed to open \(url.lastPathComponent): \(error)",
                                    track: track, generation: generation)
                return
            }
            self.onUpdate?()
        }
    }

    private func loadJellyfin(track: Track, sourceID: UUID, itemID: String,
                              generation: Int) {
        let started = ProcessInfo.processInfo.systemUptime
        guard let source = JellyfinSourceStore.source(id: sourceID),
              let userID = source.userID else {
            playbackFailed("Jellyfin source is unavailable for \(itemID)",
                           track: track, generation: generation)
            return
        }
        let token: String
        do {
            guard let saved = try JellyfinTokenStore.load(sourceID: sourceID, userID: userID) else {
                throw JellyfinError.missingToken
            }
            token = saved
        } catch {
            playbackFailed("Jellyfin authorization is unavailable for \(itemID): \(error)",
                           track: track, generation: generation)
            return
        }
        let client = JellyfinClient(source: source)
        Task { [weak self] in
            let result: Result<JellyfinClient.AudioItem, Error>
            do { result = .success(try await client.audioItem(itemID: itemID, token: token)) }
            catch { result = .failure(error) }
            guard let self else { return }
            await MainActor.run {
                guard generation == self.loadGeneration,
                      self.playlist.currentTrack === track else { return }
                switch result {
                case .failure(let error):
                    self.playbackFailed("Jellyfin item lookup failed for \(itemID): \(error)",
                                        track: track, generation: generation)
                case .success(let item):
                    let lookup = ProcessInfo.processInfo.systemUptime - started
                    AppLog.write("jellyfin", String(format: "item lookup ready in %.2fs", lookup))
                    let artist = item.artists?.first
                    track.applyMetadata(artist: artist, title: item.name,
                                        duration: item.duration)
                    self.loadedDuration = item.duration ?? 0
                    do {
                        let request = try client.streamRequest(itemID: itemID, token: token)
                        self.engine.startStream(request: request,
                                                duration: self.loadedDuration,
                                                autoplay: false,
                                                onReady: { [weak self] in
                            guard let self, generation == self.loadGeneration else { return }
                            guard self.failedLoadGeneration != generation else { return }
                            self.isLoading = false
                            let total = ProcessInfo.processInfo.systemUptime - started
                            AppLog.write("jellyfin", String(format: "track ready in %.2fs", total))
                            if self.wantsPlayback { self.engine.play() }
                            self.onUpdate?()
                        }, onError: { [weak self] error in
                            guard let self, generation == self.loadGeneration else { return }
                            self.playbackFailed("Jellyfin stream failed for \(itemID): \(error)",
                                                track: track, generation: generation)
                        })
                    } catch {
                        self.playbackFailed("Jellyfin request setup failed for \(itemID): \(error)",
                                            track: track, generation: generation)
                    }
                }
            }
        }
    }

    private func playbackFailed(_ message: String, track: Track, generation: Int) {
        guard generation == loadGeneration, playlist.currentTrack === track,
              failedLoadGeneration != generation else { return }
        failedLoadGeneration = generation
        isLoading = false
        loadedDuration = 0
        AppLog.write("playback", message)
        onUpdate?()
        guard wantsPlayback, let index = playlist.currentIndex else { return }
        failedLoadIndices.insert(index)
        DispatchQueue.main.async { [weak self, weak track] in
            guard let self, let track, generation == self.loadGeneration,
                  self.playlist.currentTrack === track, self.wantsPlayback else { return }
            guard self.failedLoadIndices.count < self.playlist.count else {
                AppLog.write("playback", "stopped after every queued track failed to open")
                self.wantsPlayback = false
                self.engine.stop()
                self.onUpdate?()
                return
            }
            if self.shuffle {
                let candidates = self.playlist.tracks.indices.filter {
                    !self.failedLoadIndices.contains($0)
                }
                guard let nextIndex = candidates.randomElement() else { return }
                self.playlist.setCurrent(nextIndex)
            } else if self.playlist.advance(loop: self.repeatAll) == nil {
                self.wantsPlayback = false
                self.engine.stop()
                self.onUpdate?()
                return
            }
            AppLog.write("playback", "skipping to track \((self.playlist.currentIndex ?? 0) + 1)")
            self.loadCurrent(autoplay: true)
        }
    }

    /// Synchronous loading is reserved for the offscreen render hook, which
    /// must finish populating readouts before it captures and exits.
    func loadCurrentSynchronously(autoplay: Bool) {
        guard let track = playlist.currentTrack else { return }
        loadGeneration += 1
        wantsPlayback = autoplay
        isLoading = false
        guard let url = track.url else { return }
        loadedDuration = engine.load(url: url, autoplay: autoplay) ?? 0
        if track.duration == nil { track.duration = loadedDuration }
        onUpdate?()
    }

    func togglePlayPause() {
        if playlist.currentTrack == nil { return }
        if isLoading {
            wantsPlayback.toggle()
            onUpdate?()
            return
        }
        if engine.currentTime == 0 && !engine.isPlaying && loadedDuration == 0 {
            loadCurrent(autoplay: true)
        } else {
            engine.togglePlayPause()
        }
    }

    func play() {
        if isLoading {
            wantsPlayback = true
            onUpdate?()
            return
        }
        if !engine.isPlaying && loadedDuration == 0 {
            loadCurrent(autoplay: true)
        } else {
            engine.play()
        }
    }

    func pause() {
        if isLoading {
            wantsPlayback = false
            onUpdate?()
        } else if engine.isPlaying {
            engine.pause()
        }
    }

    func stop() {
        wantsPlayback = false
        engine.stop()
        onUpdate?()
    }

    func next(auto: Bool = false) {
        guard !playlist.isEmpty else { return }
        if !auto { failedLoadIndices.removeAll() }
        if shuffle {
            if let index = playlist.randomIndex(excluding: playlist.currentIndex) {
                playIndex(index)
            }
            return
        }
        if playlist.advance(loop: repeatAll) != nil {
            loadCurrent(autoplay: true)
        } else if auto {
            engine.stop()
        }
    }

    func previous() {
        guard !playlist.isEmpty else { return }
        failedLoadIndices.removeAll()
        if shuffle {
            if let index = playlist.randomIndex(excluding: playlist.currentIndex) {
                playIndex(index)
            }
            return
        }
        if playlist.previous(loop: repeatAll) != nil {
            loadCurrent(autoplay: true)
        }
    }

    func setVolume(_ value: Float) {
        engine.volume = max(0, min(1, value))
        onUpdate?()
    }

    /// Set stereo balance in -1...+1, with a small detent at center.
    func setBalance(_ value: Double) {
        let clamped = max(-1, min(1, value))
        engine.balance = abs(clamped) < 0.08 ? 0 : Float(clamped)
        onUpdate?()
    }

    func seek(toFraction fraction: Double) {
        engine.seek(toFraction: fraction)
    }

    func toggleShuffle() { shuffle.toggle(); onUpdate?() }
    func toggleRepeat() { repeatAll.toggle(); onUpdate?() }

    // MARK: Equalizer control

    func setEQEnabled(_ enabled: Bool) {
        eqEnabled = enabled
        engine.eqEnabled = enabled
        persistEQ()
        onUpdate?()
    }

    func toggleEQ() { setEQEnabled(!eqEnabled) }

    func setAutoEnabled(_ enabled: Bool) {
        autoEnabled = enabled
        refreshPreamp()
        persistEQ()
        onUpdate?()
    }

    func toggleAuto() { setAutoEnabled(!autoEnabled) }

    /// Set the preamp from the slider. Ignored while AUTO manages it.
    func setPreamp(dB: Double) {
        manualPreamp = clampGain(dB)
        if !autoEnabled {
            preamp = manualPreamp
            engine.setPreamp(dB: preamp)
        }
        persistEQ()
        onUpdate?()
    }

    func setBandGain(_ index: Int, dB: Double) {
        guard bandGains.indices.contains(index) else { return }
        bandGains[index] = clampGain(dB)
        engine.setBandGain(index, dB: bandGains[index])
        if autoEnabled { refreshPreamp() }
        persistEQ()
        onUpdate?()
    }

    func applyPreset(_ preset: EQPreset) {
        for i in bandGains.indices {
            let value = i < preset.bands.count ? clampGain(preset.bands[i]) : 0
            bandGains[i] = value
            engine.setBandGain(i, dB: value)
        }
        if preset.preamp != 0 { manualPreamp = clampGain(preset.preamp) }
        refreshPreamp()
        persistEQ()
        onUpdate?()
    }

    func resetEQ() {
        manualPreamp = 0
        for i in bandGains.indices {
            bandGains[i] = 0
            engine.setBandGain(i, dB: 0)
        }
        refreshPreamp()
        persistEQ()
        onUpdate?()
    }

    // MARK: User presets

    func saveUserPreset(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        EQStore.saveUserPreset(name: trimmed, bands: bandGains)
        onUpdate?()
    }

    func deleteUserPreset(named name: String) {
        EQStore.deleteUserPreset(name: name)
        onUpdate?()
    }

    // MARK: EQ internals

    private func clampGain(_ dB: Double) -> Double { max(-12, min(12, dB)) }

    private func refreshPreamp() {
        preamp = autoEnabled ? autoPreamp : manualPreamp
        engine.setPreamp(dB: preamp)
    }

    private func persistEQ() {
        EQStore.saveState(EQStore.State(enabled: eqEnabled, auto: autoEnabled,
                                        preamp: manualPreamp, bands: bandGains))
    }

    private func restoreEQ() {
        guard let state = EQStore.loadState() else { return }
        eqEnabled = state.enabled
        autoEnabled = state.auto
        manualPreamp = clampGain(state.preamp)
        bandGains = state.bands.map(clampGain)
        engine.eqEnabled = eqEnabled
        for (i, gain) in bandGains.enumerated() { engine.setBandGain(i, dB: gain) }
        refreshPreamp()
    }

    // MARK: Import

    /// Append externally-built tracks (e.g. Library search results) to the
    /// playlist, optionally starting playback at the first one added.
    func add(_ tracks: [Track], play: Bool) {
        guard !tracks.isEmpty else { return }
        let firstNew = playlist.count
        playlist.append(tracks)
        if play {
            playIndex(firstNew)
        }
        onUpdate?()
    }

    /// Insert tracks right after the current track (they play next) without
    /// interrupting playback. Falls back to appending when nothing is current.
    func playNext(_ tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        if let cur = playlist.currentIndex {
            playlist.insert(tracks, at: cur + 1)
        } else {
            playlist.append(tracks)
        }
        onUpdate?()
    }

    func importURLs(_ urls: [URL], replace: Bool, loadSynchronously: Bool = false) {
        let tracks = PlaylistImporter.tracks(from: urls)
        guard !tracks.isEmpty else { return }
        if replace {
            playlist.replace(with: tracks)
            if loadSynchronously {
                loadCurrentSynchronously(autoplay: false)
            } else {
                loadCurrent(autoplay: false)
            }
        } else {
            playlist.append(tracks)
        }
        loadMetadata()
    }

    /// Enrich the current playlist with embedded Artist/Title/duration tags.
    func loadMetadata() {
        metadataLoader.load(playlist.tracks) { [weak self] in self?.onUpdate?() }
    }

    private func trackFinished() {
        failedLoadIndices.removeAll()
        next(auto: true)
    }
}
