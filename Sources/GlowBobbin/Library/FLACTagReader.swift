import Foundation

/// Native FLAC VORBIS_COMMENT blocks use little-endian lengths, unlike the
/// surrounding FLAC block headers. Read metadata only; skip artwork and audio.
enum FLACTagReader {
    static func read(from url: URL) -> AudioTags? {
        guard url.isFileURL, let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        do {
            guard try file.read(upToCount: 4) == Data("fLaC".utf8) else { return nil }
            let end = try file.seekToEnd()
            try file.seek(toOffset: 4)
            for _ in 0..<4096 {
                guard !Task.isCancelled,
                      let header = try file.read(upToCount: 4), header.count == 4 else { return nil }
                let length = Int(header[1]) << 16 | Int(header[2]) << 8 | Int(header[3])
                let offset = try file.offset()
                guard offset <= end, UInt64(length) <= end - offset else { return nil }
                if header[0] & 0x7f == 4 {
                    guard let block = try file.read(upToCount: length), block.count == length else { return nil }
                    return parse(block)
                }
                try file.seek(toOffset: offset + UInt64(length))
                if header[0] & 0x80 != 0 { break }
            }
        } catch { return nil }
        return nil
    }

    static func parse(_ data: Data) -> AudioTags? {
        var cursor = 0
        func integer() -> Int? {
            guard data.count - cursor >= 4 else { return nil }
            defer { cursor += 4 }
            return (0..<4).reduce(0) { $0 | Int(data[cursor + $1]) << ($1 * 8) }
        }
        func bytes(_ count: Int) -> Data? {
            guard count <= data.count - cursor else { return nil }
            defer { cursor += count }
            return data.subdata(in: cursor..<cursor + count)
        }
        guard let vendorLength = integer(), bytes(vendorLength) != nil,
              let count = integer(), count <= (data.count - cursor) / 4 else { return nil }
        var tags = AudioTags()
        for _ in 0..<count {
            guard let length = integer(), let entry = bytes(length) else { return nil }
            guard let text = String(data: entry, encoding: .utf8),
                  let equals = text.firstIndex(of: "="),
                  let value = AudioTagParse.blank(String(text[text.index(after: equals)...])) else { continue }
            switch text[..<equals].uppercased() {
            case "TITLE": if tags.title == nil { tags.title = value }
            case "ARTIST": if tags.artist == nil { tags.artist = value }
            case "ALBUM": if tags.album == nil { tags.album = value }
            case "ALBUMARTIST", "ALBUM ARTIST": if tags.albumArtist == nil { tags.albumArtist = value }
            case "TRACKNUMBER": if tags.trackNo == nil { tags.trackNo = AudioTagParse.leadingInt(value) }
            case "DISCNUMBER": if tags.discNo == nil { tags.discNo = AudioTagParse.leadingInt(value) }
            case "DATE", "YEAR": if tags.year == nil { tags.year = AudioTagParse.year(from: value) }
            case "GENRE": if tags.genre == nil { tags.genre = value }
            case "BPM", "TEMPO":
                if tags.bpm == nil, let bpm = Double(value), bpm.isFinite, bpm > 0 { tags.bpm = bpm }
            case "INITIALKEY", "KEY": if tags.key == nil { tags.key = value }
            default: break
            }
        }
        return tags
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
}
