/// Pure z-order logic for the docked window group (main / equalizer / playlist).
///
/// When any group window becomes key, the WHOLE visible group must come forward
/// together (Winamp behaviour) — not just the clicked window. Clicking a
/// companion (playlist/eq) previously left the main window behind because it was
/// omitted from the raise. The key window is raised LAST so it ends up on top
/// when the windows overlap.
enum WindowGroupOrder {
    /// The order in which to raise the group so `key` ends up frontmost: every
    /// other visible window first, then `key` last. Hidden windows are skipped.
    static func raiseSequence<T: AnyObject>(group: [T], visible: (T) -> Bool, key: T) -> [T] {
        let others = group.filter { $0 !== key && visible($0) }
        return visible(key) ? others + [key] : others
    }
}
