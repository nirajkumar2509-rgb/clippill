import AppKit

// Top-level code runs on the main thread; Swift 5 mode doesn't infer that for us.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
