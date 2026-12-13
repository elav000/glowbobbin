import Foundation
import ImageIO

/// Native FLAC PICTURE blocks (RFC 9639 §8.8). Reads only metadata, never audio
/// frames; prefers a decodable front cover, then the first decodable picture.
enum FLACArtworkReader {
    static func read(from url: URL) -> Data? {
        guard url.isFileURL, let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        do {
            guard try file.read(upToCount: 4) == Data("fLaC".utf8) else { return nil }
            let end = try file.seekToEnd()
            try file.seek(toOffset: 4)
            var fallback: Data?
            // Bound work even for a file containing millions of empty blocks.
            for _ in 0..<4096 {
                guard !Task.isCancelled,
                      let header = try file.read(upToCount: 4), header.count == 4 else { break }
                let length = Int(header[1]) << 16 | Int(header[2]) << 8 | Int(header[3])
                let offset = try file.offset()
                guard offset <= end, UInt64(length) <= end - offset else { break }
                if header[0] & 0x7f == 6 {
                    guard let block = try file.read(upToCount: length), block.count == length else { break }
                    if let picture = parse(block),
                       let source = CGImageSourceCreateWithData(picture.data as CFData, nil),
                       CGImageSourceGetCount(source) > 0 {
                        if picture.type == 3 { return picture.data }
                        if fallback == nil { fallback = picture.data }
                    }
                } else {
                    try file.seek(toOffset: offset + UInt64(length))
                }
                if header[0] & 0x80 != 0 { break }
            }
            return fallback
        } catch { return nil }
    }

    private static func parse(_ data: Data) -> (type: Int, data: Data)? {
        var cursor = 0
        func integer() -> Int? {
            guard data.count - cursor >= 4 else { return nil }
            defer { cursor += 4 }
            return data[cursor..<cursor + 4].reduce(0) { ($0 << 8) | Int($1) }
        }
        func bytes(_ count: Int) -> Data? {
            guard count <= data.count - cursor else { return nil }
            defer { cursor += count }
            return data.subdata(in: cursor..<cursor + count)
        }
        guard let type = integer(), let mimeLength = integer(),
              let mime = bytes(mimeLength), mime != Data("-->".utf8),
              let descriptionLength = integer(), bytes(descriptionLength) != nil,
              integer() != nil, integer() != nil, integer() != nil, integer() != nil,
              let imageLength = integer(), imageLength > 0,
              let image = bytes(imageLength), cursor == data.count else { return nil }
        return (type, image)
    }
}
