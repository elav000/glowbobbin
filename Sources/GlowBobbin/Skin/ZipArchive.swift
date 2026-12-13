import Foundation
import Compression

/// Minimal ZIP reader for `.wsz` skins (which are plain ZIP archives).
/// Parses the central directory and inflates each entry with libcompression.
/// Supports STORED (method 0) and DEFLATE (method 8) entries — all a classic
/// Winamp skin uses.
enum ZipArchive {

    /// Returns a map of lowercased entry filename (basename, no directory) to
    /// its raw uncompressed bytes. Directory entries are skipped.
    static func entries(from data: Data) -> [String: Data]? {
        let bytes = [UInt8](data)
        guard let eocd = findEOCD(bytes) else { return nil }

        var result: [String: Data] = [:]
        var offset = eocd.centralDirOffset
        for _ in 0..<eocd.entryCount {
            guard offset + 46 <= bytes.count,
                  readU32(bytes, offset) == 0x0201_4b50 else { break }

            let method = Int(readU16(bytes, offset + 10))
            let compressedSize = Int(readU32(bytes, offset + 20))
            let uncompressedSize = Int(readU32(bytes, offset + 24))
            let nameLen = Int(readU16(bytes, offset + 28))
            let extraLen = Int(readU16(bytes, offset + 30))
            let commentLen = Int(readU16(bytes, offset + 32))
            let localOffset = Int(readU32(bytes, offset + 42))

            let nameStart = offset + 46
            guard nameStart + nameLen <= bytes.count else { break }
            let name = String(decoding: bytes[nameStart..<nameStart + nameLen], as: UTF8.self)

            if let payload = inflateEntry(bytes, localOffset: localOffset,
                                          method: method,
                                          compressedSize: compressedSize,
                                          uncompressedSize: uncompressedSize),
               !name.hasSuffix("/") {
                let base = (name as NSString).lastPathComponent.lowercased()
                if !base.isEmpty { result[base] = payload }
            }

            offset = nameStart + nameLen + extraLen + commentLen
        }
        return result.isEmpty ? nil : result
    }

    // MARK: - Entry inflate

    private static func inflateEntry(_ bytes: [UInt8], localOffset: Int, method: Int,
                                     compressedSize: Int, uncompressedSize: Int) -> Data? {
        // Local header: 30 bytes fixed + name + extra, then data.
        guard localOffset + 30 <= bytes.count,
              readU32(bytes, localOffset) == 0x0403_4b50 else { return nil }
        let nameLen = Int(readU16(bytes, localOffset + 26))
        let extraLen = Int(readU16(bytes, localOffset + 28))
        let dataStart = localOffset + 30 + nameLen + extraLen
        guard dataStart + compressedSize <= bytes.count else { return nil }

        let slice = Array(bytes[dataStart..<dataStart + compressedSize])
        switch method {
        case 0: // stored
            return Data(slice)
        case 8: // deflate
            return inflate(slice, expectedSize: uncompressedSize)
        default:
            return nil
        }
    }

    /// Raw DEFLATE inflate. Apple's COMPRESSION_ZLIB codec is headerless raw
    /// deflate (RFC 1951), matching ZIP method 8.
    private static func inflate(_ input: [UInt8], expectedSize: Int) -> Data? {
        guard expectedSize > 0 else { return Data() }
        var output = [UInt8](repeating: 0, count: expectedSize)
        let written = input.withUnsafeBufferPointer { inBuf in
            output.withUnsafeMutableBufferPointer { outBuf in
                compression_decode_buffer(outBuf.baseAddress!, expectedSize,
                                          inBuf.baseAddress!, input.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expectedSize else { return nil }
        return Data(output)
    }

    // MARK: - Central directory location

    private struct EOCD { let centralDirOffset: Int; let entryCount: Int }

    private static func findEOCD(_ bytes: [UInt8]) -> EOCD? {
        // EOCD signature 0x06054b50; scan backwards (comment can be up to 64KB).
        let sig: UInt32 = 0x0605_4b50
        let minPos = max(0, bytes.count - 65_557)
        var i = bytes.count - 22
        while i >= minPos {
            if readU32(bytes, i) == sig {
                let count = Int(readU16(bytes, i + 10))
                let offset = Int(readU32(bytes, i + 16))
                return EOCD(centralDirOffset: offset, entryCount: count)
            }
            i -= 1
        }
        return nil
    }

    // MARK: - Little-endian readers

    private static func readU16(_ b: [UInt8], _ i: Int) -> UInt16 {
        UInt16(b[i]) | (UInt16(b[i + 1]) << 8)
    }

    private static func readU32(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) | (UInt32(b[i + 1]) << 8) | (UInt32(b[i + 2]) << 16) | (UInt32(b[i + 3]) << 24)
    }
}
