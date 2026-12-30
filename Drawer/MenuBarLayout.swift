import AppKit

/// Reads the macOS 27 menu bar through Accessibility, to find which apps' icons are in
/// the drawer. From macOS 27, `MenuBarAgent` draws each display's menu bar as one window,
/// so status items are no longer in the window list, and AppKit reports Drawer's own
/// frames from whichever display's copy it likes. The Accessibility tree has every
/// display's real layout: one window per display, one slot per status item, each with
/// the process that owns it. Needs Accessibility permission.
enum MenuBarLayout {
    /// One display's menu bar, in Accessibility coordinates (same x as AppKit).
    struct Display {
        let frame: CGRect
        let slots: [Slot]

        /// The slot for one of Drawer's items, matched by its window's width.
        func slot(for item: NSStatusItem) -> MenuBarSlot? {
            guard let width = item.button?.window?.frame.width else { return nil }
            return uniqueSlot(width: width, among: slots.filter(\.isDrawers).map(\.slot))
        }
    }

    struct Slot {
        let slot: MenuBarSlot
        /// The app that owns the status item (`MenuBarAgent` for system items).
        let owner: pid_t
        let isDrawers: Bool
    }

    static let agentBundleID = "com.apple.MenuBarAgent"
    private static let messagingTimeout: Float = 0.5

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt that leads to System Settings → Privacy & Security →
    /// Accessibility. Returns whether Drawer is already allowed.
    @discardableResult
    static func requestTrust() -> Bool {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
    }

    /// Each display's menu bar. `MenuBarAgent` keeps a window per display per Space;
    /// the first one with a given frame is the one showing.
    static func displays() -> [Display] {
        Perf.interval("displays") { readDisplays() }
    }

    private static func readDisplays() -> [Display] {
        guard let agent = NSRunningApplication.runningApplications(withBundleIdentifier: agentBundleID).first else { return [] }
        let element = AXUIElementCreateApplication(agent.processIdentifier)
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        let ownPID = ProcessInfo.processInfo.processIdentifier

        var seen: [CGRect] = []
        return children(of: element).compactMap { window -> Display? in
            guard let windowFrame = frame(of: window), windowFrame.width > 0, !seen.contains(windowFrame) else { return nil }
            seen.append(windowFrame)
            // macOS 27.0 lists each system slot twice (a plain element and a group with
            // the same frame); 27.2 lists one group per slot, with a role. Keep one per frame.
            let candidates = children(of: window).compactMap { element -> (element: AXUIElement, frame: CGRect, noRole: Bool)? in
                guard let slotFrame = frame(of: element), slotFrame.width > 0 else { return nil }
                return (element, slotFrame, ((value(of: element, kAXRoleAttribute) as String?) ?? "").isEmpty)
            }
            let keep = slotIndicesToKeep(frames: candidates.map(\.frame), hasNoRole: candidates.map(\.noRole))
            let slots = keep.compactMap { i -> Slot? in
                let (element, slotFrame, _) = candidates[i]
                guard let host = children(of: element).first else { return nil }
                var pid: pid_t = 0
                AXUIElementGetPid(host, &pid)
                return Slot(slot: MenuBarSlot(minX: slotFrame.minX, width: slotFrame.width), owner: pid, isDrawers: pid == ownPID)
            }
            return Display(frame: windowFrame, slots: slots)
        }
    }

    /// The clock on one display's menu bar: the element to press, and its slot's frame
    /// for hit-testing clicks (Accessibility coordinates).
    struct Clock {
        let element: AXUIElement
        let frame: CGRect
    }

    private static let clockIdentifier = "com.apple.menuextra.clock"

    /// The clock on every display's menu bar. Slow (up to a few seconds), so call it off
    /// the main thread and keep the result.
    static func clocks() -> [Clock] {
        Perf.interval("clocks") { readClocks() }
    }

    private static func readClocks() -> [Clock] {
        guard let agent = NSRunningApplication.runningApplications(withBundleIdentifier: agentBundleID).first else { return [] }
        let element = AXUIElementCreateApplication(agent.processIdentifier)
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        var seen: [CGRect] = []
        var found: [Clock] = []
        for window in children(of: element) {
            guard let windowFrame = frame(of: window), windowFrame.width > 0, !seen.contains(windowFrame) else { continue }
            seen.append(windowFrame)
            for slot in children(of: window) {
                guard let slotFrame = frame(of: slot), slotFrame.width > 0,
                      let clock = descendant(of: slot, identifier: clockIdentifier, depth: 3) else { continue }
                found.append(Clock(element: clock, frame: slotFrame))
                break
            }
        }
        return found
    }

    /// Whether Notification Center is on screen (its full-display window, layer 21).
    static var notificationCenterIsOpen: Bool {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return false }
        return windows.contains {
            ($0[kCGWindowOwnerName as String] as? String) == "Notification Center"
                && ($0[kCGWindowLayer as String] as? Int) == 21
        }
    }

    private static func descendant(of element: AXUIElement, identifier: String, depth: Int) -> AXUIElement? {
        if (value(of: element, kAXIdentifierAttribute) as String?) == identifier { return element }
        guard depth > 0 else { return nil }
        for child in children(of: element) {
            if let match = descendant(of: child, identifier: identifier, depth: depth - 1) { return match }
        }
        return nil
    }

    // MARK: - Accessibility helpers

    private static func value<T>(of element: AXUIElement, _ attribute: String) -> T? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? T
    }

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        value(of: element, kAXChildrenAttribute) ?? []
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        guard let position: AXValue = value(of: element, kAXPositionAttribute),
              let size: AXValue = value(of: element, kAXSizeAttribute) else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &origin), AXValueGetValue(size, .cgSize, &extent) else { return nil }
        return CGRect(origin: origin, size: extent)
    }
}
