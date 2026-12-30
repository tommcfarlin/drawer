import AppKit

// Plain AppKit startup. Drawer lives entirely in the menu bar; there are no windows
// (`LSUIElement` is set in Info.plist). `NSApplication.delegate` is a weak reference,
// so the delegate is held by this top-level constant for the whole run.
MainActor.assumeIsolated {
    let delegate = AppDelegate()
    let app = NSApplication.shared
    app.delegate = delegate
    app.run()
}
