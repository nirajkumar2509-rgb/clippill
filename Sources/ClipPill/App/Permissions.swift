import AppKit
import ApplicationServices

enum Permissions {
    /// Needed for hold ⌘V and for pasting on the user's behalf.
    static var accessibilityGranted: Bool { AXIsProcessTrusted() }

    /// Shows the macOS prompt that leads to System Settings › Privacy & Security › Accessibility.
    static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
