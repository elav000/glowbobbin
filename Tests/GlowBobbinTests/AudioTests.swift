import XCTest
import AVFoundation
import Compression
@testable import GlowBobbin

final class SpectrumAnalyzerTests: XCTestCase {
    private func sineBuffer(frequency: Double, frames: Int = 1024, sampleRate: Double = 44100)
        -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        let data = buffer.floatChannelData![0]
        for i in 0..<frames {
            data[i] = Float(sin(2 * Double.pi * frequency * Double(i) / sampleRate))
        }
        return buffer
    }

    func testPeaksInExpectedBandForTone() {
        let analyzer = SpectrumAnalyzer(bandCount: 19)
        analyzer.write(sineBuffer(frequency: 1000))
        for _ in 0..<3 { analyzer.computeFrame() }

        let levels = analyzer.levels()
        let peakBand = levels.enumerated().max { $0.element < $1.element }?.offset ?? -1
        // ~1 kHz should land around band 10 for a 40 Hz–16 kHz log scale.
        XCTAssertTrue((9...11).contains(peakBand), "peak band was \(peakBand)")
        XCTAssertGreaterThan(levels[peakBand], 0.5)
    }

    func testSilenceProducesNoLevels() {
        let analyzer = SpectrumAnalyzer(bandCount: 19)
        analyzer.computeFrame()
        XCTAssertTrue(analyzer.levels().allSatisfy { $0 == 0 })
    }

    func testResetClearsLevels() {
        let analyzer = SpectrumAnalyzer(bandCount: 19)
        analyzer.write(sineBuffer(frequency: 500))
        analyzer.computeFrame()
        analyzer.reset()
        XCTAssertTrue(analyzer.levels().allSatisfy { $0 == 0 })
        XCTAssertTrue(analyzer.peaks().allSatisfy { $0 == 0 })
        XCTAssertTrue(analyzer.waveform().allSatisfy { $0 == 0 })
    }

    func testOscilloscopeUsesRecentPCMWithoutChangingSpectrum() {
        let analyzer = SpectrumAnalyzer(bandCount: 19)
        analyzer.write(sineBuffer(frequency: 500))
        analyzer.computeFrame()
        let waveform = analyzer.waveform()
        XCTAssertEqual(waveform.count, 76)
        XCTAssertTrue(waveform.contains { $0 > 0.5 })
        XCTAssertTrue(waveform.contains { $0 < -0.5 })
        XCTAssertTrue(analyzer.levels().contains { $0 > 0 })
    }

    func testPeakNeverBelowLevel() {
        let analyzer = SpectrumAnalyzer(bandCount: 19)
        analyzer.write(sineBuffer(frequency: 2000))
        for _ in 0..<3 { analyzer.computeFrame() }
        let levels = analyzer.levels()
        let peaks = analyzer.peaks()
        for i in levels.indices {
            XCTAssertGreaterThanOrEqual(peaks[i], levels[i] - 0.0001)
        }
    }
}

final class ZipArchiveTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("glowbobbin-zip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// Build a .zip with `/usr/bin/zip`; `stored` forces no compression (-0).
    private func makeZip(files: [String: String], stored: Bool) throws -> Data {
        let src = dir.appendingPathComponent("src-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        for (name, contents) in files {
            try contents.write(to: src.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let zipURL = dir.appendingPathComponent("\(UUID().uuidString).zip")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        var args = ["-q", "-r", "-j"]
        if stored { args.append("-0") }
        args.append(zipURL.path)
        args.append(contentsOf: files.keys.map { src.appendingPathComponent($0).path })
        process.arguments = args
        try process.run()
        process.waitUntilExit()
        return try Data(contentsOf: zipURL)
    }

    func testReadsDeflatedEntries() throws {
        // A repetitive, highly compressible payload forces DEFLATE.
        let payload = String(repeating: "GlowBobbin ", count: 500)
        let data = try makeZip(files: ["viscolor.txt": payload, "small.txt": "hi"], stored: false)
        let entries = ZipArchive.entries(from: data)
        XCTAssertEqual(entries?["viscolor.txt"].flatMap { String(data: $0, encoding: .utf8) }, payload)
        XCTAssertEqual(entries?["small.txt"].flatMap { String(data: $0, encoding: .utf8) }, "hi")
    }

    func testReadsStoredEntries() throws {
        let data = try makeZip(files: ["pledit.txt": "Normal=#00FF00"], stored: true)
        let entries = ZipArchive.entries(from: data)
        XCTAssertEqual(entries?["pledit.txt"].flatMap { String(data: $0, encoding: .utf8) }, "Normal=#00FF00")
    }

    func testLowercasesEntryNames() throws {
        let data = try makeZip(files: ["MAIN.BMP": "notreallyabitmap"], stored: true)
        let entries = ZipArchive.entries(from: data)
        XCTAssertNotNil(entries?["main.bmp"])
    }

    func testReturnsNilForGarbage() {
        XCTAssertNil(ZipArchive.entries(from: Data("not a zip".utf8)))
    }
}
