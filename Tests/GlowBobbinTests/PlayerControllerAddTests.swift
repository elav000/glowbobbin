import XCTest
import AVFoundation
@testable import GlowBobbin

final class PlayerControllerAddTests: XCTestCase {
    private var audioURL: URL!

    override func setUpWithError() throws {
        audioURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("glowbobbin-load-\(UUID().uuidString).wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        let file = try AVAudioFile(forWriting: audioURL, settings: format.settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_024)!
        buffer.frameLength = 1_024
        try file.write(from: buffer)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: audioURL)
    }

    private func track(_ name: String) -> Track {
        Track(url: URL(fileURLWithPath: "/tmp/\(name).mp3"))
    }

    func testStartingPlaybackReturnsWhileFileOpenIsBlocked() throws {
        let openerStarted = expectation(description: "opener started")
        let allowOpen = DispatchSemaphore(value: 0)
        let engine = AudioEngine(
            openQueue: DispatchQueue(label: "test.audio-open"),
            openFile: { [audioURL] _ in
                openerStarted.fulfill()
                allowOpen.wait()
                return try AVAudioFile(forReading: audioURL!)
            })
        let controller = PlayerController(engine: engine)
        controller.playlist.append([Track(url: audioURL)])

        controller.playIndex(0)

        XCTAssertTrue(controller.isLoading)
        wait(for: [openerStarted], timeout: 1)
        allowOpen.signal()
    }

    func testPlaybackSkipsFailedFilesAndOpensNextTrack() {
        let openedNext = expectation(description: "opened next playable track")
        let engine = AudioEngine(openFile: { [audioURL] url in
            guard url == audioURL else { throw CocoaError(.fileReadNoSuchFile) }
            return try AVAudioFile(forReading: url)
        })
        let controller = PlayerController(engine: engine)
        controller.playlist.append([track("missing-one"), track("missing-two"), Track(url: audioURL)])
        controller.onUpdate = {
            if controller.playlist.currentIndex == 2, controller.duration > 0,
               !controller.isLoading {
                openedNext.fulfill()
                controller.onUpdate = nil
            }
        }

        controller.playIndex(0)

        wait(for: [openedNext], timeout: 3)
        XCTAssertEqual(controller.playlist.currentIndex, 2)
        XCTAssertGreaterThan(controller.duration, 0)
    }

    func testPlaybackStopsAfterEveryTrackFailsWithRepeatEnabled() {
        let secondAttempt = expectation(description: "second failed track attempted")
        let lock = NSLock()
        var attempts = 0
        let engine = AudioEngine(openFile: { _ in
            lock.lock()
            attempts += 1
            if attempts == 2 { secondAttempt.fulfill() }
            lock.unlock()
            throw CocoaError(.fileReadNoSuchFile)
        })
        let controller = PlayerController(engine: engine)
        controller.playlist.append([track("missing-one"), track("missing-two")])
        controller.repeatAll = true

        controller.playIndex(0)

        wait(for: [secondAttempt], timeout: 3)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        lock.lock()
        let finalAttempts = attempts
        lock.unlock()
        XCTAssertEqual(finalAttempts, 2)
        XCTAssertFalse(controller.isLoading)
        XCTAssertFalse(controller.isPlaying)
    }

    func testAddAppendsWithoutPlaying() {
        let c = PlayerController()
        c.add([track("a"), track("b")], play: false)
        XCTAssertEqual(c.playlist.count, 2)
        XCTAssertFalse(c.isPlaying)
    }

    func testAddToNonEmptyKeepsExistingOrder() {
        let c = PlayerController()
        c.add([track("a")], play: false)
        c.add([track("b")], play: false)
        XCTAssertEqual(c.playlist.count, 2)
        XCTAssertEqual(c.playlist.track(at: 1)?.url?.lastPathComponent, "b.mp3")
    }

    func testPlayNextInsertsAfterCurrentWithoutChangingIt() {
        let c = PlayerController()
        c.add([track("a"), track("b"), track("c")], play: false)   // current = index 0 (a)
        c.playlist.setCurrent(1)                                    // current = b
        let b = c.playlist.currentTrack
        c.playNext([track("x"), track("y")])
        // Inserted right after b: a, b, x, y, c
        XCTAssertEqual(c.playlist.tracks.map { $0.url!.lastPathComponent },
                       ["a.mp3", "b.mp3", "x.mp3", "y.mp3", "c.mp3"])
        // The currently-playing track is still b (same instance, index shifted with it).
        XCTAssertTrue(c.playlist.currentTrack === b)
        XCTAssertEqual(c.playlist.currentIndex, 1)
    }

    func testPlayNextOnEmptyAppends() {
        let c = PlayerController()
        c.playNext([track("a")])
        XCTAssertEqual(c.playlist.count, 1)
        XCTAssertEqual(c.playlist.currentIndex, 0)
    }
}
