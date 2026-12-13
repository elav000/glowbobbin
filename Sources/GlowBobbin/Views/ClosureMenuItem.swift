import AppKit

/// An `NSMenuItem` that runs a closure when chosen. `NSMenuItem` itself takes
/// no closure, so this stores one and dispatches through a single selector.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, enabled: Bool = true, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        self.target = self
        self.isEnabled = enabled
    }

    required init(coder: NSCoder) { fatalError("init(coder:) unused") }

    @objc private func fire() { handler() }
}
