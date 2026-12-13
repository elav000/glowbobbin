import AVFoundation

/// Loads embedded `Artist` / `Title` / duration from audio files and applies
/// them to `Track`s, refreshing the UI as each resolves. Work runs sequentially
/// off the main thread; a new `load` cancels any in-flight pass so replacing the
/// playlist abandons stale work. Track mutation and the callback happen on main.
final class MetadataLoader {
    private var task: Task<Void, Never>?

    func load(_ tracks: [Track], onTrackUpdated: @escaping () -> Void) {
        task?.cancel()
        let pending = tracks.filter { !$0.metadataLoaded && $0.url != nil }
        guard !pending.isEmpty else { return }

        task = Task {
            for track in pending {
                if Task.isCancelled { break }
                guard let url = track.url else { continue }
                let info = await MetadataLoader.read(url)
                if Task.isCancelled { break }
                await MainActor.run {
                    track.applyMetadata(artist: info.artist, title: info.title, duration: info.duration)
                    onTrackUpdated()
                }
            }
        }
    }

    // MARK: Reading

    struct Info { let artist: String?; let title: String?; let duration: TimeInterval? }

    static func read(_ url: URL) async -> Info {
        if url.pathExtension.lowercased() == "flac" {
            let tags = await AudioTagReader.live(url)
            return Info(artist: tags.artist, title: tags.title, duration: tags.duration)
        }
        let asset = AVURLAsset(url: url)
        var artist: String?
        var title: String?
        var seconds: TimeInterval?

        if let metadata = try? await asset.load(.commonMetadata) {
            for item in metadata {
                switch item.commonKey {
                case .commonKeyArtist:
                    artist = try? await item.load(.stringValue)
                case .commonKeyTitle:
                    title = try? await item.load(.stringValue)
                default:
                    break
                }
            }
        }
        if let duration = try? await asset.load(.duration), duration.isNumeric {
            seconds = CMTimeGetSeconds(duration)
        }
        return Info(artist: artist, title: title, duration: seconds)
    }
}
