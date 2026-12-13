import AppKit

/// A window that can host cursors: reports its kind, current size, shade state,
/// the pointer location in its (flipped) content coords (nil if the pointer is
/// off the content or in a transparent shaped area), and whether it is the
/// frontmost window under the pointer with the app active.
protocol CursorHost: AnyObject {
    var kind: WindowKind { get }
    var contentSize: CGSize { get }
    var isShaded: Bool { get }
    func pointInContent() -> CGPoint?
    func isFrontmostUnderPointer() -> Bool
}

/// Drives skin cursors: resolves the region → cursor for the current instant,
/// sets it (only when it changes), and re-polls while a host is hovered. Side
/// effects are injected for testing. `schedule(delay, work)` runs `work` after
/// `delay` seconds (production: a one-shot timer on `.common`).
final class CursorController {
    var skin: Skin?

    private let now: () -> TimeInterval
    private let setCursorFn: (NSCursor) -> Void
    private let schedule: (TimeInterval, @escaping () -> Void) -> Void
    private let idlePoll: TimeInterval = 0.1     // coarse re-poll for static/nil regions

    private weak var active: CursorHost?
    private var paused = false
    private var currentName: CursorName?
    private var currentWindow: WindowKind?
    private var animStart: TimeInterval = 0
    private var lastSet: NSCursor?
    private var generation = 0                    // single-flight scheduling token

    init(now: @escaping () -> TimeInterval,
         setCursor: @escaping (NSCursor) -> Void,
         schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void) {
        self.now = now; self.setCursorFn = setCursor; self.schedule = schedule
    }

    func enter(_ host: CursorHost) { active = host; paused = false; resetResolution(); pump() }

    func exit(_ host: CursorHost) {
        guard active === host else { return }     // ignore stale exits
        active = nil; resetResolution(); restoreArrow()
    }

    func skinChanged() { resetResolution(); pump() }
    func shadeChanged() { resetResolution(); pump() }
    func appBecameActive() { paused = false; pump() }
    func appResignedActive() {
        paused = true
        lastSet = nil                             // the system reclaims the cursor
        // keep `active` so we can resume when the app reactivates
    }

    /// Single resolve+set step (no rescheduling) — for tests and event pokes.
    func tick() { resolveAndSet() }

    // MARK: Private

    private func pump() { generation &+= 1; tickAndReschedule(generation) }

    private func tickAndReschedule(_ gen: Int) {
        guard gen == generation else { return }   // superseded by a newer pump
        let anim = resolveAndSet()
        guard !paused, active != nil else { return }
        let delay = (anim?.isAnimated ?? false)
            ? anim!.secondsUntilNextStep(elapsed: now() - animStart)
            : idlePoll
        schedule(delay) { [weak self] in self?.tickAndReschedule(gen) }
    }

    @discardableResult
    private func resolveAndSet() -> AnimatedCursor? {
        guard !paused, let host = active, let skin = skin else { return nil }
        guard host.isFrontmostUnderPointer(), let p = host.pointInContent() else {
            restoreArrow(); return nil
        }
        let name = CursorRegion.name(at: p, window: host.kind,
                                     size: host.contentSize, shaded: host.isShaded)
        guard let anim = skin.cursor(name) else { restoreArrow(); return nil }
        if name != currentName || host.kind != currentWindow {
            currentName = name; currentWindow = host.kind; animStart = now()
        }
        let cursor = anim.cursor(atElapsed: now() - animStart)
        if cursor !== lastSet { lastSet = cursor; setCursorFn(cursor) }
        return anim
    }

    private func resetResolution() { currentName = nil; currentWindow = nil; animStart = now() }

    private func restoreArrow() {
        currentName = nil; currentWindow = nil
        if lastSet !== NSCursor.arrow { lastSet = NSCursor.arrow; setCursorFn(NSCursor.arrow) }
    }
}
