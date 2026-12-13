import AVFoundation

/// Embedded metadata read from an audio file.
struct AudioTags {
    var artist: String?
    var title: String?
    var album: String?
    var albumArtist: String?
    var trackNo: Int?
    var discNo: Int?
    var year: Int?
    var genre: String?
    var duration: TimeInterval?
    var bitrate: Int?          // kbps
    var sampleRate: Int?       // Hz
    var channels: Int?
    var bitDepth: Int?         // lossless only
    var codec: String?
    var bpm: Double?
    var key: String?
}

/// Injectable async tag reader so callers can be tested with a fake.
typealias TagReader = @Sendable (URL) async -> AudioTags

/// Pure parsing of messy tag encodings (unit-tested).
enum AudioTagParse {
    /// A tag that exists but holds only whitespace is the same as no tag. It
    /// must become nil, not "", or display fallbacks like `title ?? filename`
    /// silently render an empty row.
    static func blank(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }

    static func blankingEmptyStrings(_ tags: AudioTags) -> AudioTags {
        var t = tags
        t.artist = blank(t.artist)
        t.title = blank(t.title)
        t.album = blank(t.album)
        t.albumArtist = blank(t.albumArtist)
        t.genre = blank(t.genre)
        t.key = blank(t.key)
        t.codec = blank(t.codec)
        return t
    }

    /// BPM arrives as a string ("128", "128.5") or a number depending on the
    /// tag format.
    static func bpm(_ item: AVMetadataItem) async -> Double? {
        if let n = try? await item.load(.numberValue), n.doubleValue > 0 { return n.doubleValue }
        if let s = try? await item.load(.stringValue), let d = Double(s.trimmingCharacters(in: .whitespaces)),
           d > 0 { return d }
        return nil
    }

    /// Four-character format IDs are big-endian ASCII; map the ones that show
    /// up in real libraries to friendly names.
    static func codecName(_ formatID: AudioFormatID) -> String? {
        switch formatID {
        case kAudioFormatMPEGLayer3:      return "MP3"
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE,
             kAudioFormatMPEG4AAC_HE_V2: return "AAC"
        case kAudioFormatAppleLossless:   return "ALAC"
        case kAudioFormatFLAC:            return "FLAC"
        case kAudioFormatLinearPCM:       return "PCM"
        case kAudioFormatOpus:            return "Opus"
        case kAudioFormatMPEGLayer1:      return "MP1"
        case kAudioFormatMPEGLayer2:      return "MP2"
        case kAudioFormatAppleIMA4:       return "IMA4"
        default:
            let chars = [24, 16, 8, 0].map { UInt8((formatID >> $0) & 0xFF) }
            let text = String(bytes: chars, encoding: .ascii)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (text?.isEmpty == false) ? text : nil
        }
    }

    static func leadingInt(_ s: String?) -> Int? {
        guard let s else { return nil }
        let head = s.trimmingCharacters(in: .whitespaces).split(separator: "/").first.map(String.init) ?? ""
        let digits = head.prefix { $0.isNumber }
        return digits.isEmpty ? nil : Int(digits)
    }
    static func year(from s: String?) -> Int? {
        guard let s else { return nil }
        let head = String(s.prefix(4))
        guard head.count == 4, head.allSatisfy(\.isNumber), let y = Int(head) else { return nil }
        return y
    }
}

/// Concrete AVFoundation-backed reader (Artist / Title / Album / duration + ID3 + iTunes).
enum AudioTagReader {
    static let live: TagReader = { url in
        let asset = AVURLAsset(url: url)
        var t = AudioTags()
        // Common (artist/title/album/duration).
        if let common = try? await asset.load(.commonMetadata) {
            for item in common {
                switch item.commonKey {
                case .commonKeyArtist:    t.artist = try? await item.load(.stringValue)
                case .commonKeyTitle:     t.title  = try? await item.load(.stringValue)
                case .commonKeyAlbumName: t.album  = try? await item.load(.stringValue)
                default: break
                }
            }
        }
        if let d = try? await asset.load(.duration), d.isNumeric { t.duration = CMTimeGetSeconds(d) }
        await AudioTagReader.readFormat(asset, into: &t)
        // Format-specific for the rest.
        let formats = (try? await asset.load(.availableMetadataFormats)) ?? []
        for format in formats {
            guard let items = try? await asset.loadMetadata(for: format) else { continue }
            for item in items {
                guard let id = item.identifier else { continue }
                switch id {
                case .id3MetadataBand, .iTunesMetadataAlbumArtist:
                    if t.albumArtist == nil { t.albumArtist = try? await item.load(.stringValue) }
                case .id3MetadataTrackNumber, .iTunesMetadataTrackNumber:
                    if t.trackNo == nil { t.trackNo = await trackInt(item) }
                case .id3MetadataPartOfASet, .iTunesMetadataDiscNumber:
                    if t.discNo == nil { t.discNo = await trackInt(item) }
                case .id3MetadataYear, .id3MetadataRecordingTime, .iTunesMetadataReleaseDate:
                    if t.year == nil { t.year = AudioTagParse.year(from: try? await item.load(.stringValue)) }
                case .id3MetadataContentType, .iTunesMetadataUserGenre:
                    if t.genre == nil { t.genre = try? await item.load(.stringValue) }
                case .id3MetadataBeatsPerMinute, .iTunesMetadataBeatsPerMin:
                    if t.bpm == nil { t.bpm = await AudioTagParse.bpm(item) }
                case .id3MetadataInitialKey:
                    if t.key == nil { t.key = try? await item.load(.stringValue) }
                default: break
                }
            }
        }
        if url.pathExtension.lowercased() == "flac", let native = FLACTagReader.read(from: url) {
            FLACTagReader.merge(native, into: &t)
        }
        if url.pathExtension.lowercased() == "wav", let native = WAVTagReader.read(from: url) {
            WAVTagReader.merge(native.tags, into: &t)
        }
        return AudioTagParse.blankingEmptyStrings(t)
    }

    /// Bitrate, sample rate, channels, bit depth and codec come from the audio
    /// track itself rather than the tags, so they work for WAV and FLAC — which
    /// usually carry no bitrate tag at all.
    static func readFormat(_ asset: AVURLAsset, into t: inout AudioTags) async {
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else { return }
        if let rate = try? await track.load(.estimatedDataRate), rate > 0 {
            t.bitrate = Int((rate / 1000).rounded())
        }
        guard let descriptions = try? await track.load(.formatDescriptions),
              let description = descriptions.first else { return }
        if let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee {
            if basic.mSampleRate > 0 { t.sampleRate = Int(basic.mSampleRate) }
            if basic.mChannelsPerFrame > 0 { t.channels = Int(basic.mChannelsPerFrame) }
            if basic.mBitsPerChannel > 0 { t.bitDepth = Int(basic.mBitsPerChannel) }
            t.codec = AudioTagParse.codecName(basic.mFormatID)
        }
    }

    /// iTunes trkn/disk are binary atoms (index in bytes 2..3); ID3 is "n/total"
    private static func trackInt(_ item: AVMetadataItem) async -> Int? {
        if let s = try? await item.load(.stringValue), let n = AudioTagParse.leadingInt(s) { return n }
        if let d = try? await item.load(.dataValue), d.count >= 4 {
            return Int(d[2]) << 8 | Int(d[3])
        }
        return nil
    }
}
