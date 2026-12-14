import AppKit

/// Finds where the text cursor is in the app in front, so the quick list can open next to it.
/// Works in most native apps; returns nil where the app doesn't report it.
enum CaretLocator {
    static func caretRect() -> NSRect? {
        let system = AXUIElementCreateSystemWide()
        // An app that is busy must not freeze ClipPill (and with it, ⌘V) for seconds.
        AXUIElementSetMessagingTimeout(system, 0.1)
        var focusedValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedValue) == .success,
              let focusedValue, CFGetTypeID(focusedValue) == AXUIElementGetTypeID()
        else { return nil }
        let element = focusedValue as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.1)

        var rangeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeValue) == .success,
              let rangeValue
        else { return nil }

        var boundsValue: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                         rangeValue, &boundsValue) == .success,
              let boundsValue, CFGetTypeID(boundsValue) == AXValueGetTypeID()
        else { return nil }

        var rect = CGRect.zero
        guard AXValueGetValue(boundsValue as! AXValue, .cgRect, &rect), rect.height > 0,
              let primary = NSScreen.screens.first
        else { return nil }
        // Accessibility uses top-left screen coordinates; AppKit uses bottom-left.
        return NSRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: max(rect.width, 1), height: rect.height)
    }
}
