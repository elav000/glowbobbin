import AppKit

// Entry point. SwiftPM executable targets that define `main.swift` run its
// top-level code, so we build the NSApplication here manually (no storyboard,
// no Info.plist required to run during development).
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.activate(ignoringOtherApps: true)
app.run()
