import Foundation

/// Multi-row selection state for the playlist, with an anchor for shift-range
/// selection. Pure and unit-tested; the view owns an instance.
struct PlaylistSelection {
    private(set) var indices: Set<Int> = []
    private(set) var anchor: Int?

    func contains(_ i: Int) -> Bool { indices.contains(i) }

    /// Plain click: select just this row; it becomes the anchor.
    mutating func selectSingle(_ i: Int) {
        indices = [i]
        anchor = i
    }

    /// Shift-click: select the inclusive span from the anchor to `i`.
    mutating func selectRange(to i: Int) {
        let start = anchor ?? i
        indices = Set(stride(from: min(start, i), through: max(start, i), by: 1))
    }

    /// Cmd-click: toggle this row; it becomes the anchor.
    mutating func toggle(_ i: Int) {
        if indices.contains(i) { indices.remove(i) } else { indices.insert(i) }
        anchor = i
    }

    mutating func selectAll(count: Int) {
        indices = count > 0 ? Set(0..<count) : []
        anchor = count > 0 ? 0 : nil
    }

    mutating func selectNone() { clear() }

    mutating func invert(count: Int) {
        guard count > 0 else { indices = []; return }
        indices = Set(0..<count).subtracting(indices)
    }

    /// Reconcile after `moved` rows are dragged to insertion point `destination`
    /// (pre-move coordinates): the selection follows them into the contiguous
    /// block they now occupy.
    mutating func moved(_ moved: IndexSet, to destination: Int) {
        guard !moved.isEmpty else { return }
        let start = max(0, destination - moved.count(in: 0..<destination))
        indices = Set(start..<(start + moved.count))
        anchor = start
    }

    mutating func clear() {
        indices = []
        anchor = nil
    }

    /// Reconcile after `removed` rows are deleted: drop removed indices and
    /// shift survivors down by the count of removed indices below each.
    mutating func removed(_ removed: IndexSet, newCount: Int) {
        indices = Set(indices.subtracting(removed).map { $0 - removed.count(in: 0..<$0) })
        if let a = anchor {
            anchor = removed.contains(a) ? nil : a - removed.count(in: 0..<a)
        }
    }
}
