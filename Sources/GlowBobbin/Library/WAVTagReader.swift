import Foundation

/// Reads metadata stored in RIFF/WAVE chunks. Mp3tag writes an ID3v2 tag in
/// an `id3 ` chunk; older WAV tools commonly use the nested LIST/INFO chunk.
enum WAVTagReader {
    struct Result {
        var tags = AudioTags()
        var artwork: Data?
    }

    static func read(from url: URL) -> Result? {
        guard url.isFileURL, let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        do {
            guard let header = try file.read(upToCount: 12),
                  header.starts(with: Data("RIFF".utf8)),
                  header.subdata(in: 8..<12) == Data("WAVE".utf8) else { return nil }
            try file.seek(toOffset: 12)
            let end = try file.seekToEnd()
            try file.seek(toOffset: 12)
            var result = Result()
            for _ in 0..<4096 {
                guard !Task.isCancelled else { break }
                let header = try file.read(upToCount: 8)
                guard let header, header.count == 8 else { break }
                let id = String(decoding: header.prefix(4), as: UTF8.self)
                let length = Int(UInt32(header[4]) | UInt32(header[5]) << 8 |
                                  UInt32(header[6]) << 16 | UInt32(header[7]) << 24)
                let offset = try file.offset()
                guard offset <= end, UInt64(length) <= end - offset else { break }
                if (id == "LIST" || id == "id3 ") && length <= 16 * 1024 * 1024 {
                    guard let data = try file.read(upToCount: length), data.count == length else { break }
                    switch id {
                    case "LIST": parseInfo(data, into: &result.tags)
                    case "id3 ": parseID3(data, into: &result)
                    default: break
                    }
                } else {
                    // WAV data chunks can be hundreds of MB. Only metadata
                    // chunks need to be loaded into memory.
                    try file.seek(toOffset: offset + UInt64(length))
                }
                if length & 1 != 0 { try file.seek(toOffset: try file.offset() + 1) }
            }
            return result.tagsAreEmpty && result.artwork == nil ? nil : result
        } catch { return nil }
    }

    private static func parseInfo(_ data: Data, into tags: inout AudioTags) {
        guard data.count >= 4, data.prefix(4) == Data("INFO".utf8) else { return }
        var cursor = 4
        while cursor + 8 <= data.count {
            let id = String(decoding: data[cursor..<cursor + 4], as: UTF8.self)
            let length = Int(UInt32(data[cursor + 4]) | UInt32(data[cursor + 5]) << 8 |
                              UInt32(data[cursor + 6]) << 16 | UInt32(data[cursor + 7]) << 24)
            cursor += 8
            guard length <= data.count - cursor else { return }
            let value = String(bytes: data[cursor..<cursor + length].prefix { $0 != 0 }, encoding: .windowsCP1252)
            cursor += length + (length & 1)
            apply(value: value, key: id, to: &tags)
        }
    }

    private static func parseID3(_ data: Data, into result: inout Result) {
        guard data.count >= 10, data.prefix(3) == Data("ID3".utf8) else { return }
        let version = data[3]
        // The ID3 tag header uses a synchsafe length in both v2.3 and v2.4.
        // Frame lengths below use big-endian integers in v2.3.
        let bodyLength = syncSafe(data[6..<10])
        let limit = min(data.count, 10 + bodyLength)
        var cursor = 10
        while cursor + 10 <= limit {
            let id = String(decoding: data[cursor..<cursor + 4], as: UTF8.self)
            if id.allSatisfy({ $0 == "\0" || $0 == " " }) { break }
            let size = version >= 4 ? syncSafe(data[cursor + 4..<cursor + 8]) : bigEndian(data[cursor + 4..<cursor + 8])
            cursor += 10
            guard size <= limit - cursor else { break }
            let frame = data[cursor..<cursor + size]
            if id == "APIC", result.artwork == nil { result.artwork = parseAPIC(frame) }
            else if id.hasPrefix("T"), let text = parseText(frame) { apply(value: text, key: id, to: &result.tags, override: true) }
            cursor += size
        }
    }

    private static func parseAPIC(_ frame: Data.SubSequence) -> Data? {
        guard frame.count > 4 else { return nil }
        let encoding = frame[frame.startIndex]
        var i = frame.startIndex + 1
        while i < frame.endIndex, frame[i] != 0 { i += 1 }
        guard i < frame.endIndex else { return nil }
        i += 2 // MIME terminator and picture type byte
        guard i <= frame.endIndex else { return nil }
        let terminator: Int
        if encoding == 1 || encoding == 2 { terminator = 2 } else { terminator = 1 }
        while i + terminator <= frame.endIndex {
            if frame[i..<i + terminator].allSatisfy({ $0 == 0 }) { i += terminator; break }
            i += terminator
        }
        guard i < frame.endIndex else { return nil }
        return Data(frame[i..<frame.endIndex])
    }

    private static func parseText(_ frame: Data.SubSequence) -> String? {
        guard let encoding = frame.first else { return nil }
        var raw = Data(frame.dropFirst())
        if encoding == 1 || encoding == 2 {
            // UTF-16 text legitimately contains zero bytes between characters;
            // only a double zero terminates the frame.
            // The terminator is aligned to the UTF-16 code-unit boundary. A
            // character's low byte can itself be zero, so an arbitrary double
            // zero search would truncate the final character (for example,
            // "Roll" becoming "Rol").
            if let end = raw.indices.dropLast().first(where: {
                ($0 - raw.startIndex - 2) % 2 == 0 && raw[$0] == 0 && raw[$0 + 1] == 0
            }) {
                raw.removeSubrange(end...)
            }
        } else if let end = raw.firstIndex(of: 0) {
            raw.removeSubrange(end...)
        }
        switch encoding {
        case 1: return String(data: raw, encoding: .utf16)
        case 2: return String(data: raw, encoding: .utf16BigEndian)
        case 3: return String(data: raw, encoding: .utf8)
        default: return String(data: raw, encoding: .windowsCP1252)
        }
    }

    private static func apply(value: String?, key: String, to tags: inout AudioTags, override: Bool = false) {
        guard let value = AudioTagParse.blank(value) else { return }
        switch key.uppercased() {
        case "TIT2", "INAM": if override || tags.title == nil { tags.title = value }
        case "TPE1", "IART": if override || tags.artist == nil { tags.artist = value }
        case "TALB", "IPRD": if override || tags.album == nil { tags.album = value }
        case "TPE2": if override || tags.albumArtist == nil { tags.albumArtist = value }
        case "TRCK", "ITRK": if override || tags.trackNo == nil { tags.trackNo = AudioTagParse.leadingInt(value) }
        case "TPOS": if override || tags.discNo == nil { tags.discNo = AudioTagParse.leadingInt(value) }
        case "TYER", "TDRC", "ICRD": if override || tags.year == nil { tags.year = AudioTagParse.year(from: value) }
        case "TCON", "IGNR": if override || tags.genre == nil { tags.genre = value }
        case "TBPM": if override || tags.bpm == nil { tags.bpm = Double(value) }
        case "TKEY": if override || tags.key == nil { tags.key = value }
        default: break
        }
    }

    static func merge(_ native: AudioTags, into tags: inout AudioTags) {
        tags.title = native.title ?? tags.title
        tags.artist = native.artist ?? tags.artist
        tags.album = native.album ?? tags.album
        tags.albumArtist = native.albumArtist ?? tags.albumArtist
        tags.trackNo = native.trackNo ?? tags.trackNo
        tags.discNo = native.discNo ?? tags.discNo
        tags.year = native.year ?? tags.year
        tags.genre = native.genre ?? tags.genre
        tags.bpm = native.bpm ?? tags.bpm
        tags.key = native.key ?? tags.key
    }

    private static func bigEndian(_ bytes: Data.SubSequence) -> Int {
        bytes.reduce(0) { ($0 << 8) | Int($1) }
    }

    private static func syncSafe(_ bytes: Data.SubSequence) -> Int {
        bytes.reduce(0) { ($0 << 7) | Int($1 & 0x7f) }
    }
}

private extension WAVTagReader.Result {
    var tagsAreEmpty: Bool {
        tags.artist == nil && tags.title == nil && tags.album == nil && tags.trackNo == nil
    }
}
