import MediaPlayer

enum MediaKeyCommand: Equatable {
    case previous
    case togglePlayPause
    case next

    /// Hardware-independent key codes used by AppKit for F7, F8, and F9.
    init?(keyCode: UInt16) {
        switch keyCode {
        case 98: self = .previous
        case 100: self = .togglePlayPause
        case 101: self = .next
        default: return nil
        }
    }
}

/// Connects macOS's system media commands (including the playback keys when
/// GlowBobbin is in the background) to the player's transport actions.
final class SystemMediaControls {
    private struct PublishedState {
        let trackID: ObjectIdentifier
        let title: String
        let artist: String?
        let duration: TimeInterval
        let elapsed: TimeInterval
        let isPlaying: Bool
        let uptime: TimeInterval
    }

    private let commandCenter: MPRemoteCommandCenter
    private var targets: [(command: MPRemoteCommand, token: Any)] = []
    private var commandsEnabled: Bool?
    private var publishedState: PublishedState?
    private var publishedEmptyState = false

    init(previous: @escaping () -> Void,
         play: @escaping () -> Void,
         pause: @escaping () -> Void,
         togglePlayPause: @escaping () -> Void,
         next: @escaping () -> Void,
         commandCenter: MPRemoteCommandCenter = .shared()) {
        self.commandCenter = commandCenter
        register(commandCenter.previousTrackCommand, action: previous)
        register(commandCenter.playCommand, action: play)
        register(commandCenter.pauseCommand, action: pause)
        register(commandCenter.togglePlayPauseCommand, action: togglePlayPause)
        register(commandCenter.nextTrackCommand, action: next)
        setCommandsEnabled(false)
    }

    deinit {
        for target in targets {
            target.command.removeTarget(target.token)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    func update(track: Track?, elapsed: TimeInterval, duration: TimeInterval,
                isPlaying: Bool) {
        let hasTrack = track != nil
        setCommandsEnabled(hasTrack)

        guard let track else {
            guard !publishedEmptyState else { return }
            publishedState = nil
            publishedEmptyState = true
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            MPNowPlayingInfoCenter.default().playbackState = .stopped
            return
        }

        let title = track.taggedTitle ?? track.explicitTitle ?? track.displayTitle
        let artist = track.taggedArtist.flatMap { $0.isEmpty ? nil : $0 }
        let now = ProcessInfo.processInfo.systemUptime
        if let old = publishedState {
            let expectedElapsed = old.isPlaying ? old.elapsed + max(0, now - old.uptime) : old.elapsed
            let metadataChanged = old.trackID != ObjectIdentifier(track)
                || old.title != title || old.artist != artist || old.duration != duration
            let playbackChanged = old.isPlaying != isPlaying
            let positionChanged = abs(expectedElapsed - elapsed) > 1
            guard metadataChanged || playbackChanged || positionChanged else { return }
        }
        publishedEmptyState = false
        publishedState = PublishedState(
            trackID: ObjectIdentifier(track), title: title, artist: artist,
            duration: duration, elapsed: elapsed, isPlaying: isPlaying, uptime: now)

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, elapsed),
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if let artist {
            info[MPMediaItemPropertyArtist] = artist
        }
        if duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }

    private func register(_ command: MPRemoteCommand, action: @escaping () -> Void) {
        let token = command.addTarget { _ in
            DispatchQueue.main.async(execute: action)
            return .success
        }
        targets.append((command, token))
    }

    private func setCommandsEnabled(_ enabled: Bool) {
        guard commandsEnabled != enabled else { return }
        commandsEnabled = enabled
        commandCenter.previousTrackCommand.isEnabled = enabled
        commandCenter.playCommand.isEnabled = enabled
        commandCenter.pauseCommand.isEnabled = enabled
        commandCenter.togglePlayPauseCommand.isEnabled = enabled
        commandCenter.nextTrackCommand.isEnabled = enabled
    }
}
