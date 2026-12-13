import AVFoundation
import XCTest
@testable import GlowBobbin

final class JellyfinDownloadsTests: XCTestCase {
    private var directory: URL!
    private var store: JellyfinDownloads!
    private let reference = TrackReference.jellyfin(sourceID: UUID(), itemID: "song")

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = JellyfinDownloads(directory: directory.appendingPathComponent("downloads"))
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    private func audio() throws -> URL {
        let url = directory.appendingPathComponent(UUID().uuidString + ".tmp")
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        // Generate WAV, then give it the extension used by a download task.
        let wav = url.appendingPathExtension("wav")
        do {
            let file = try AVAudioFile(forWriting: wav, settings: format.settings)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)!
            buffer.frameLength = 1024
            try file.write(from: buffer)
        }
        try FileManager.default.moveItem(at: wav, to: url)
        return url
    }

    func testOriginalPersistsAcrossLaunchAndIsScopedToSource() throws {
        let file = try audio()
        try store.install(file: file, reference: reference, container: nil,
                          title: "Song", artist: "Artist", duration: 1)
        let relaunched = JellyfinDownloads(directory: directory.appendingPathComponent("downloads"))
        let url = try XCTUnwrap(relaunched.localURL(for: reference))
        XCTAssertGreaterThan(try AVAudioFile(forReading: url).length, 0)
        XCTAssertEqual(relaunched.metadata(for: reference)?.title, "Song")
        XCTAssertNil(relaunched.localURL(for: .jellyfin(sourceID: UUID(), itemID: "song")))
        XCTAssertTrue(reference.playlistEntry.hasPrefix("glowbobbin-jellyfin:"))
        try relaunched.remove(reference)
        XCTAssertNil(store.localURL(for: reference))
    }

    func testFailedTransferAndInvalidAudioNeverBecomePlayable() async throws {
        for status in [403, 206] {
            let file = try audio()
            let request = URLRequest(url: URL(string: "https://example.invalid/audio")!)
            do {
                try await store.download(reference: reference, request: request, container: "wav",
                    title: nil, artist: nil, duration: nil, transfer: { _ in
                        (file, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
                    })
                XCTFail("Partial/error response must fail")
            } catch { }
            XCTAssertNil(store.localURL(for: reference))
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        }
        let invalid = directory.appendingPathComponent("invalid")
        try Data("<html>Sign in</html>".utf8).write(to: invalid)
        XCTAssertThrowsError(try store.install(file: invalid, reference: reference, container: "wav",
                                              title: nil, artist: nil, duration: nil))
        XCTAssertNil(store.localURL(for: reference))
    }

    func testContentLengthMismatchAndCancellationDiscardTemporaryAudio() async throws {
        let request = URLRequest(url: URL(string: "https://example.invalid/audio")!)
        let file = try audio()
        do {
            try await store.download(reference: reference, request: request, container: "wav",
                title: nil, artist: nil, duration: nil, transfer: { _ in
                    (file, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                        headerFields: ["Content-Length": "9999999"])!)
                })
            XCTFail("Incomplete file must fail")
        } catch { }
        XCTAssertNil(store.localURL(for: reference))
        let cancelledFile = try audio()
        let worker = Task {
            try await store.download(reference: reference, request: request, container: "wav",
                title: nil, artist: nil, duration: nil, transfer: { _ in
                    withUnsafeCurrentTask { $0?.cancel() }
                    return (cancelledFile, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                })
        }
        do { try await worker.value; XCTFail("Cancelled download must fail") } catch { }
        XCTAssertNil(store.localURL(for: reference))
        XCTAssertFalse(FileManager.default.fileExists(atPath: cancelledFile.path))
    }

    func testDownloadedTrackLoadsWithoutServerAccountOrToken() throws {
        try store.install(file: audio(), reference: reference, container: nil,
                          title: "Offline Song", artist: "Offline Artist", duration: 1)
        let controller = PlayerController(downloads: store)
        let track = Track(reference: reference)
        controller.playlist.append([track])
        controller.playlist.setCurrent(0)
        let ready = expectation(description: "offline audio prepared")
        controller.onUpdate = {
            if !controller.isLoading && controller.duration > 0 {
                controller.onUpdate = nil
                ready.fulfill()
            }
        }
        controller.loadCurrent(autoplay: false)
        wait(for: [ready], timeout: 3)
        XCTAssertEqual(track.displayTitle, "Offline Artist - Offline Song")
        XCTAssertEqual(track.reference, reference)
        XCTAssertNil(track.url)
    }

    func testSuccessfulTransferPublishesAudioWithoutRequestCredentials() async throws {
        let file = try audio()
        var request = URLRequest(url: URL(string: "https://example.invalid/audio")!)
        request.setValue("private-token", forHTTPHeaderField: "Authorization")
        try await store.download(reference: reference, request: request, container: "wav",
            title: "Song", artist: "Artist", duration: 1, transfer: { _ in
                (file, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            })
        let url = try XCTUnwrap(store.localURL(for: reference))
        XCTAssertGreaterThan(try AVAudioFile(forReading: url).length, 0)
        let metadata = try String(contentsOf: url.deletingLastPathComponent().appendingPathComponent("metadata.json"))
        XCTAssertFalse(metadata.contains("private-token"))
        XCTAssertFalse(metadata.contains("example.invalid"))
    }

    func testAlbumDownloadsAreSerialAndDeduplicateRepeatedRequests() throws {
        let bytes = try Data(contentsOf: audio())
        let metrics = TransferMetrics()
        let source = UUID()
        func row(_ id: String) -> LibraryRow {
            LibraryRow(path: id, root: "remote", filename: id, artist: "Artist", albumArtist: "Artist",
                album: "Album", title: id, trackNo: 1, discNo: 1, year: nil, genre: nil,
                duration: 1, size: 0, mtime: 0, tagsRead: 1,
                remoteReference: .jellyfin(sourceID: source, itemID: id))
        }
        let folder = directory!
        let coordinator = JellyfinDownloadCoordinator(downloads: store,
            requestProvider: { _ in URLRequest(url: URL(string: "https://example.invalid/audio")!) },
            transfer: { request in
                metrics.enter()
                defer { metrics.leave() }
                try await Task.sleep(nanoseconds: 20_000_000)
                let file = folder.appendingPathComponent(UUID().uuidString)
                try bytes.write(to: file)
                return (file, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            })
        let finished = expectation(description: "album downloaded")
        coordinator.onChange = {
            if coordinator.status == "2 downloaded" { coordinator.onChange = nil; finished.fulfill() }
        }
        let rows = [row("one"), row("two")]
        coordinator.download(rows + rows)
        coordinator.download(rows)
        wait(for: [finished], timeout: 3)
        XCTAssertEqual(metrics.requests, 2)
        XCTAssertEqual(metrics.maximum, 1)
        XCTAssertEqual(coordinator.state(for: rows), "Downloaded")
        coordinator.remove(rows)
        XCTAssertEqual(coordinator.state(for: rows), "Download")
    }

    func testCancellingAlbumKeepsCompletedSongsAndStopsRemainingWork() throws {
        let bytes = try Data(contentsOf: audio())
        let folder = directory!
        let source = UUID()
        let rows = ["one", "two", "three"].map { id in
            LibraryRow(path: id, root: "remote", filename: id, artist: "Artist", albumArtist: "Artist",
                album: "Album", title: id, trackNo: 1, discNo: 1, year: nil, genre: nil,
                duration: 1, size: 0, mtime: 0, tagsRead: 1,
                remoteReference: .jellyfin(sourceID: source, itemID: id))
        }
        let coordinator = JellyfinDownloadCoordinator(downloads: store,
            requestProvider: { reference in
                guard case .jellyfin(_, let item) = reference else { throw JellyfinError.invalidItemID }
                return URLRequest(url: URL(string: "https://example.invalid/" + item)!)
            }, transfer: { request in
                if request.url?.lastPathComponent != "one" { try await Task.sleep(nanoseconds: 500_000_000) }
                let file = folder.appendingPathComponent(UUID().uuidString)
                try bytes.write(to: file)
                return (file, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            })
        let finished = expectation(description: "cancelled album")
        var cancelled = false
        coordinator.onChange = {
            if coordinator.status == "Downloading 2 of 3…", !cancelled {
                cancelled = true
                DispatchQueue.main.async { coordinator.remove(rows) }
            }
            if cancelled, coordinator.status == "1 downloaded" {
                coordinator.onChange = nil
                finished.fulfill()
            }
        }
        coordinator.download(rows)
        wait(for: [finished], timeout: 3)
        XCTAssertNotNil(store.localURL(for: rows[0].remoteReference!))
        XCTAssertNil(store.localURL(for: rows[1].remoteReference!))
        XCTAssertNil(store.localURL(for: rows[2].remoteReference!))
    }
}

private final class TransferMetrics: @unchecked Sendable {
    private let lock = NSLock()
    private var active = 0
    private(set) var requests = 0
    private(set) var maximum = 0
    func enter() {
        lock.lock(); defer { lock.unlock() }
        active += 1; requests += 1; maximum = max(maximum, active)
    }
    func leave() { lock.lock(); active -= 1; lock.unlock() }
}
