import Foundation

/// Ordered list of tracks with a notion of the "current" item.
final class Playlist {
    private(set) var tracks: [Track] = []
    private(set) var currentIndex: Int? = nil

    var onChange: (() -> Void)?

    var isEmpty: Bool { tracks.isEmpty }
    var count: Int { tracks.count }

    var currentTrack: Track? {
        guard let i = currentIndex, tracks.indices.contains(i) else { return nil }
        return tracks[i]
    }

    func track(at index: Int) -> Track? {
        tracks.indices.contains(index) ? tracks[index] : nil
    }

    // MARK: Mutation

    func replace(with newTracks: [Track]) {
        tracks = newTracks
        currentIndex = newTracks.isEmpty ? nil : 0
        onChange?()
    }

    func append(_ newTracks: [Track]) {
        let wasEmpty = tracks.isEmpty
        tracks.append(contentsOf: newTracks)
        if wasEmpty && !tracks.isEmpty { currentIndex = 0 }
        onChange?()
    }

    /// Insert tracks at `index` (clamped to 0...count), keeping the currently
    /// playing track pointed at the same instance.
    func insert(_ newTracks: [Track], at index: Int) {
        guard !newTracks.isEmpty else { return }
        let wasEmpty = tracks.isEmpty
        let i = max(0, min(index, tracks.count))
        tracks.insert(contentsOf: newTracks, at: i)
        if wasEmpty {
            currentIndex = 0
        } else if let cur = currentIndex, i <= cur {
            currentIndex = cur + newTracks.count
        }
        onChange?()
    }

    func clear() {
        tracks.removeAll()
        currentIndex = nil
        onChange?()
    }

    func removeTrack(at index: Int) {
        guard tracks.indices.contains(index) else { return }
        tracks.remove(at: index)
        if let cur = currentIndex {
            if index < cur { currentIndex = cur - 1 }
            else if index == cur { currentIndex = tracks.isEmpty ? nil : min(cur, tracks.count - 1) }
        }
        onChange?()
    }

    // MARK: Batch / reorder (current-playing track tracked by instance)

    func removeTracks(at indices: IndexSet) {
        let current = currentTrack
        let oldIndex = currentIndex
        let removedBelowOld = oldIndex.map { indices.count(in: 0..<$0) } ?? 0
        for i in indices.sorted().reversed() where tracks.indices.contains(i) {
            tracks.remove(at: i)
        }
        if let current, let idx = tracks.firstIndex(where: { $0 === current }) {
            currentIndex = idx                                  // current survived
        } else if tracks.isEmpty {
            currentIndex = nil
        } else if let oldIndex {
            currentIndex = min(oldIndex - removedBelowOld, tracks.count - 1)
        }
        onChange?()
    }

    /// Move `indices` so they land at the insertion point `destination`, which
    /// is interpreted against the *pre-move* array (0...count), the way an
    /// NSTableView drop row is. The moved rows keep their relative order and
    /// collapse into one contiguous block; dropping a block onto itself is a
    /// no-op (no `onChange`, so the view doesn't churn).
    func move(indices: IndexSet, to destination: Int) {
        let valid = indices.filteredIndexSet { tracks.indices.contains($0) }
        guard !valid.isEmpty else { return }
        let dest = max(0, min(destination, tracks.count))

        let moving = valid.map { tracks[$0] }
        var reordered = tracks
        for i in valid.sorted().reversed() { reordered.remove(at: i) }
        reordered.insert(contentsOf: moving, at: dest - valid.count(in: 0..<dest))

        guard !reordered.elementsEqual(tracks, by: { $0 === $1 }) else { return }
        reorder { $0 = reordered }
    }

    /// Keep only `indices`, dropping everything else. A no-op for an empty
    /// selection: the skinned menus have no disabled state, so "crop to nothing"
    /// must not wipe the playlist.
    func crop(to indices: IndexSet) {
        guard !indices.isEmpty else { return }
        removeTracks(at: IndexSet((0..<tracks.count).filter { !indices.contains($0) }))
    }

    func removeMissingFiles() {        let current = currentTrack
        tracks.removeAll {
            guard let url = $0.url, url.isFileURL else { return false }
            return !FileManager.default.fileExists(atPath: url.path)
        }
        currentIndex = current.flatMap { c in tracks.firstIndex { $0 === c } }
        onChange?()
    }

    func sort(by comparator: TrackSort) {
        reorder { $0.sort(by: comparator.areInIncreasingOrder) }
    }

    func reverse() {
        reorder { $0.reverse() }
    }

    func randomizeOrder() {
        reorder { $0.shuffle() }
    }

    /// Apply an in-place reordering, keeping `currentIndex` on the same instance.
    private func reorder(_ body: (inout [Track]) -> Void) {
        let current = currentTrack
        body(&tracks)
        currentIndex = current.flatMap { c in tracks.firstIndex { $0 === c } }
        onChange?()
    }

    // MARK: Navigation

    func setCurrent(_ index: Int) {
        guard tracks.indices.contains(index) else { return }
        currentIndex = index
        onChange?()
    }

    @discardableResult
    func advance(loop: Bool) -> Track? {
        guard !tracks.isEmpty else { return nil }
        guard let cur = currentIndex else { currentIndex = 0; onChange?(); return currentTrack }
        let next = cur + 1
        if next < tracks.count {
            currentIndex = next
        } else if loop {
            currentIndex = 0
        } else {
            return nil
        }
        onChange?()
        return currentTrack
    }

    @discardableResult
    func previous(loop: Bool) -> Track? {
        guard !tracks.isEmpty else { return nil }
        guard let cur = currentIndex else { currentIndex = 0; onChange?(); return currentTrack }
        let prev = cur - 1
        if prev >= 0 {
            currentIndex = prev
        } else if loop {
            currentIndex = tracks.count - 1
        } else {
            return nil
        }
        onChange?()
        return currentTrack
    }

    func randomIndex(excluding index: Int?) -> Int? {
        guard !tracks.isEmpty else { return nil }
        if tracks.count == 1 { return 0 }
        var candidate = Int.random(in: 0..<tracks.count)
        if let index {
            while candidate == index { candidate = Int.random(in: 0..<tracks.count) }
        }
        return candidate
    }
}

/// The classic Winamp playlist sort keys.
enum TrackSort {
    case title, filename, path

    func areInIncreasingOrder(_ a: Track, _ b: Track) -> Bool {
        let (x, y): (String, String)
        switch self {
        case .title:    (x, y) = (a.displayTitle, b.displayTitle)
        case .filename: (x, y) = (a.url?.lastPathComponent ?? a.displayTitle,
                                  b.url?.lastPathComponent ?? b.displayTitle)
        case .path:     (x, y) = (a.url?.path ?? a.displayTitle,
                                  b.url?.path ?? b.displayTitle)
        }
        return x.localizedCaseInsensitiveCompare(y) == .orderedAscending
    }
}
