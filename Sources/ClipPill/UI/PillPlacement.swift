import AppKit

/// Where the pill sits: just above the Dock while the Dock is really there, otherwise at
/// the very bottom of the screen.
enum PillPlacement {
    /// The pill window is taller than the pill, with about 10 points of empty room below it.
    /// These leave a gap of 12 points above the Dock, and 4 above the edge of the screen.
    static let aboveDock: CGFloat = 2
    static let aboveEdge: CGFloat = -6

    static func originY(screen: NSRect, visible: NSRect, dockIsShowing: Bool, dockIsAtBottom: Bool, tileSize: CGFloat) -> CGFloat {
        guard dockIsShowing, dockIsAtBottom else { return screen.minY + aboveEdge }
        // With "Automatically hide the Dock" macOS reserves no room for it, so estimate its
        // height while it's out (64-point icons make a Dock of 90).
        let reserved = visible.minY - screen.minY
        return screen.minY + (reserved > 10 ? reserved : tileSize + 26) + aboveDock
    }

    @MainActor
    static func originY(on screen: NSScreen) -> CGFloat {
        let dock = UserDefaults(suiteName: "com.apple.dock")
        let tileSize = dock?.double(forKey: "tilesize") ?? 0
        return originY(screen: screen.frame, visible: screen.visibleFrame,
                       dockIsShowing: dockIsShowing(on: screen),
                       dockIsAtBottom: (dock?.string(forKey: "orientation") ?? "bottom") == "bottom",
                       tileSize: tileSize > 0 ? tileSize : 64)
    }

    /// `visibleFrame` can't tell: in full screen it still leaves room for the hidden Dock.
    /// The Dock's window is only on screen while the Dock is. Reading window positions needs
    /// no permission.
    @MainActor
    private static func dockIsShowing(on screen: NSScreen) -> Bool {
        guard let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]],
              let dockID = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier
        else { return true }
        let level = Int(CGWindowLevelForKey(.dockWindow))
        // Window positions count from the top of the main display, screens from its bottom.
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return windows.contains { window in
            guard window[kCGWindowOwnerPID as String] as? pid_t == dockID,
                  window[kCGWindowLayer as String] as? Int == level,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { return false }
            let onScreen = NSRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
            return screen.frame.contains(NSPoint(x: onScreen.midX, y: onScreen.midY))
        }
    }
}
