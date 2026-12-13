import Foundation

/// Append-only session log, so problems that only reproduce against a real
/// 20k-track library on a network share can actually be diagnosed.
///
/// Lives next to the library index in Application Support and is capped, so it
/// can be handed over wholesale without ever growing unbounded.
enum AppLog {
    private static let queue = DispatchQueue(label: "com.glowbobbin.log")
    private static let maxBytes = 2 * 1024 * 1024      // trim at 2 MB

    static var fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask)[0]
            .appendingPathComponent("GlowBobbin", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("glowbobbin.log")
    }()

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    /// `category` groups related lines, e.g. "art" or "scan".
    static func write(_ category: String, _ message: String) {
        let line = "\(stamp.string(from: Date())) [\(category)] \(message)\n"
        queue.async {
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: fileURL, options: .atomic)
            }
            trimIfNeeded()
        }
    }

    /// Keep the tail rather than letting a long scan fill the disk.
    private static func trimIfNeeded() {
        guard let size = try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size]
            as? Int, size > maxBytes else { return }
        guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return }
        let kept = text.suffix(maxBytes / 2)
        try? String(kept).write(to: fileURL, atomically: true, encoding: .utf8)
    }

    static func clear() {
        queue.sync { try? FileManager.default.removeItem(at: fileURL) }
    }

    /// Marks a new run so old lines aren't mistaken for the current session.
    static func startSession(_ version: String) {
        write("app", "--- GlowBobbin \(version) launched ---")
    }
}
