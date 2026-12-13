import AVFoundation
import XCTest
@testable import GlowBobbin

private final class InterruptedAudioURLProtocol: URLProtocol, @unchecked Sendable {
    static var audio = Data()
    static var firstLength = 0
    static var ranges = [String]()
    static let lock = NSLock()

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "jellyfin-test.invalid"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let range = request.value(forHTTPHeaderField: "Range")
        if let range {
            Self.lock.lock(); Self.ranges.append(range); Self.lock.unlock()
        }
        let start = range.flatMap { Int($0.dropFirst("bytes=".count).split(separator: "-").first ?? "") } ?? 0
        let firstRequest = start == 0
        let end = firstRequest ? Self.firstLength : Self.audio.count
        let response = HTTPURLResponse(url: request.url!, statusCode: 206,
                                       httpVersion: "HTTP/1.1",
                                       headerFields: [
                                        "Content-Length": "\(Self.audio.count - start)",
                                        "Content-Range": "bytes \(start)-\(Self.audio.count - 1)/\(Self.audio.count)"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        func deliver(_ offset: Int) {
            if offset < end {
                let next = min(end, offset + 1024)
                client?.urlProtocol(self, didLoad: Self.audio.subdata(in: offset..<next))
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.02) {
                    deliver(next)
                }
            } else if firstRequest {
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
                    self.client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
                }
            } else {
                client?.urlProtocolDidFinishLoading(self)
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { deliver(start) }
    }

    override func stopLoading() {}
}

final class JellyfinStreamDecoderTests: XCTestCase {
    func testCompressedBufferCoversPacketGaps() {
        let size = JellyfinStreamDecoder.maximumPacketSize(
            byteCount: 16_018, packetCount: 2, largestPacket: 7_159)
        XCTAssertGreaterThanOrEqual(size * 2, 16_018)
        XCTAssertEqual(size, 8_009)
    }

    func testStreamsPCMFromWAV() throws {
        func le16(_ value: UInt16) -> Data {
            Data([UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)])
        }
        func le32(_ value: UInt32) -> Data {
            le16(UInt16(truncatingIfNeeded: value)) + le16(UInt16(truncatingIfNeeded: value >> 16))
        }
        let samples = Data(repeating: 0, count: 44_100 * 2 * 2)
        var wav = Data("RIFF".utf8) + le32(UInt32(36 + samples.count)) + Data("WAVEfmt ".utf8)
        wav += le32(16) + le16(1) + le16(2) + le32(44_100)
        wav += le32(44_100 * 4) + le16(4) + le16(16)
        wav += Data("data".utf8) + le32(UInt32(samples.count)) + samples
        InterruptedAudioURLProtocol.audio = wav
        InterruptedAudioURLProtocol.firstLength = min(16_384, InterruptedAudioURLProtocol.audio.count / 2)
        InterruptedAudioURLProtocol.ranges = []
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [InterruptedAudioURLProtocol.self]
        let decoder = JellyfinStreamDecoder(
            request: URLRequest(url: URL(string: "https://jellyfin-test.invalid/audio")!),
            configuration: config)
        let done = expectation(description: "WAV finishes after a range retry")
        var decodedFrames = 0
        decoder.onPCM = { decodedFrames += Int($0.frameLength) }
        decoder.onEnd = { error in
            XCTAssertNil(error)
            done.fulfill()
        }
        try decoder.start()
        wait(for: [done], timeout: 10)
        XCTAssertGreaterThan(decodedFrames, 40_000)
        XCTAssertEqual(decoder.stallCount, 1)
        decoder.cancel()
    }

    func testDecodesBeforeCompleteDownloadAndResumesWithRange() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let wav = directory.appendingPathComponent("tone.wav")
        let m4a = directory.appendingPathComponent("tone.m4a")
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        do {
            let file = try AVAudioFile(forWriting: wav, settings: format.settings)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100 * 3)!
            buffer.frameLength = buffer.frameCapacity
            for channel in 0..<2 {
                let samples = buffer.floatChannelData![channel]
                for i in 0..<Int(buffer.frameLength) {
                    samples[i] = Float(sin(2 * Double.pi * 440 * Double(i) / 44100)) * 0.2
                }
            }
            try file.write(from: buffer)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
        process.arguments = ["-f", "m4af", "-d", "aac", "-b", "128000", wav.path, m4a.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)

        InterruptedAudioURLProtocol.audio = try Data(contentsOf: m4a)
        InterruptedAudioURLProtocol.firstLength = min(32_768, InterruptedAudioURLProtocol.audio.count / 2)
        InterruptedAudioURLProtocol.ranges = []
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [InterruptedAudioURLProtocol.self]
        let decoder = JellyfinStreamDecoder(request: URLRequest(url: URL(string: "https://jellyfin-test.invalid/audio")!),
                                           configuration: config)
        let done = expectation(description: "stream ends after range retry")
        var decodedFrames = 0
        var firstFrames = 0
        decoder.onPCM = { pcm in
            decodedFrames += Int(pcm.frameLength)
            InterruptedAudioURLProtocol.lock.lock()
            let beforeRetry = InterruptedAudioURLProtocol.ranges.count == 1
            InterruptedAudioURLProtocol.lock.unlock()
            if beforeRetry { firstFrames += Int(pcm.frameLength) }
        }
        decoder.onEnd = { error in
            XCTAssertNil(error)
            done.fulfill()
        }
        try decoder.start()
        wait(for: [done], timeout: 10)
        XCTAssertGreaterThan(firstFrames, 0)
        XCTAssertGreaterThan(decodedFrames, firstFrames)
        XCTAssertGreaterThan(decodedFrames, 110_000)
        XCTAssertEqual(decoder.stallCount, 1)
        XCTAssertEqual(InterruptedAudioURLProtocol.ranges.count, 2)
        XCTAssertTrue(InterruptedAudioURLProtocol.ranges[0].hasPrefix("bytes=0-"))
        XCTAssertTrue(InterruptedAudioURLProtocol.ranges[1].hasPrefix(
            "bytes=\(InterruptedAudioURLProtocol.firstLength)-"))
        decoder.cancel()
    }
}
