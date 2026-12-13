import AVFoundation
import CryptoKit
import Foundation

/// Durable original audio; no stream URLs or credentials are persisted.
final class JellyfinDownloads {
    static let shared = JellyfinDownloads()
    struct Metadata: Codable {
        let title: String?
        let artist: String?
        let duration: TimeInterval?
        let filename: String
    }
    private let directory: URL
    private let lock = NSRecursiveLock()

    init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("GlowBobbin/JellyfinDownloads", isDirectory: true)) {
        self.directory = directory
    }

    private func location(_ reference: TrackReference) -> URL? {
        guard case .jellyfin(let source, let item) = reference else { return nil }
        let hash = SHA256.hash(data: Data(item.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(source.uuidString, isDirectory: true)
            .appendingPathComponent(hash, isDirectory: true)
    }

    func metadata(for reference: TrackReference) -> Metadata? {
        lock.lock(); defer { lock.unlock() }
        guard let folder = location(reference),
              let data = try? Data(contentsOf: folder.appendingPathComponent("metadata.json")),
              let value = try? JSONDecoder().decode(Metadata.self, from: data),
              value.filename == (value.filename as NSString).lastPathComponent,
              FileManager.default.fileExists(atPath: folder.appendingPathComponent(value.filename).path) else { return nil }
        return value
    }

    func localURL(for reference: TrackReference) -> URL? {
        guard let folder = location(reference), let value = metadata(for: reference) else { return nil }
        return folder.appendingPathComponent(value.filename)
    }

    func sizeInBytes() -> Int64 { JellyfinCacheDirectory.sizeInBytes(at: directory) }

    func removeAll() throws {
        lock.lock(); defer { lock.unlock() }
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    func remove(_ reference: TrackReference) throws {
        lock.lock(); defer { lock.unlock() }
        guard let folder = location(reference), FileManager.default.fileExists(atPath: folder.path) else { return }
        try FileManager.default.removeItem(at: folder)
    }

    func install(file: URL, reference: TrackReference, container: String?,
                 title: String?, artist: String?, duration: TimeInterval?) throws {
        // Validate off the UI thread before making a download playable.
        let audio = try AVAudioFile(forReading: file)
        guard audio.length > 0 else { throw JellyfinError.invalidResponse }
        lock.lock(); defer { lock.unlock() }
        try Task.checkCancellation()
        guard let folder = location(reference) else { throw JellyfinError.invalidItemID }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ext = container?.lowercased() ?? "audio"
        let filename = "original." + (Track.supportedExtensions.contains(ext) ? ext : "audio")
        let destination = folder.appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
        try FileManager.default.moveItem(at: file, to: destination)
        let value = Metadata(title: title, artist: artist, duration: duration, filename: filename)
        do { try JSONEncoder().encode(value).write(to: folder.appendingPathComponent("metadata.json"), options: .atomic) }
        catch { try? FileManager.default.removeItem(at: destination); throw error }
    }

    func download(reference: TrackReference, request: URLRequest, container: String?,
                  title: String?, artist: String?, duration: TimeInterval?,
                  transfer: (URLRequest) async throws -> (URL, URLResponse) = {
                      try await URLSession.shared.download(for: $0)
                  }) async throws {
        let (temporary, response) = try await transfer(request)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw JellyfinError.invalidResponse }
        guard http.statusCode == 200 else { throw JellyfinError.httpStatus(http.statusCode) }
        let size = try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, response.expectedContentLength <= 0 || Int64(size) == response.expectedContentLength else {
            throw JellyfinError.invalidResponse
        }
        let suggested = response.suggestedFilename.map { ($0 as NSString).pathExtension.lowercased() }
        let format = suggested.flatMap { Track.supportedExtensions.contains($0) ? $0 : nil } ?? container
        try install(file: temporary, reference: reference, container: format,
                    title: title, artist: artist, duration: duration)
    }
}
