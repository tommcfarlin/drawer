import AppKit
import os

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
        /// The clock on this display, found by the same walk (only among slots the menu
        /// bar agent owns). Nil if it wasn't found; `clocks()` then looks again.
        var clock: Clock?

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
    private static let log = Logger(subsystem: "co.pressware.drawer", category: "state")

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
        let agentPID = agent.processIdentifier
        log.debug("menu bar walk: displays")

        var seen: [CGRect] = []
        return read(element, [kAXChildrenAttribute]).children.compactMap { window -> Display? in
            let windowAttributes = read(window)
            guard let windowFrame = windowAttributes.frame, !seen.contains(windowFrame) else { return nil }
            seen.append(windowFrame)
            // macOS 27.0 lists each system slot twice (a plain element and a group with
            // the same frame); 27.2 lists one group per slot, with a role. Keep one per frame.
            // Each slot's frame, role and children come back in one call.
            let candidates = windowAttributes.children.compactMap { element -> (element: AXUIElement, attributes: Attributes, frame: CGRect, noRole: Bool)? in
                let attributes = read(element, defaultAttributes + [kAXIdentifierAttribute])
                guard let slotFrame = attributes.frame else { return nil }
                return (element, attributes, slotFrame, (attributes.role ?? "").isEmpty)
            }
            let keep = slotIndicesToKeep(frames: candidates.map(\.frame), hasNoRole: candidates.map(\.noRole))
            var clock: Clock?
            let slots = keep.compactMap { i -> Slot? in
                guard let host = candidates[i].attributes.children.first else { return nil }
                var pid: pid_t = 0
                AXUIElementGetPid(host, &pid)
                // The clock is a system item, so only the agent's own slots can hold it;
                // stop at the first match. Drawer's and other apps' slots are never searched.
                if clock == nil, pid == agentPID,
                   let found = descendant(of: candidates[i].element, attributes: candidates[i].attributes, identifier: clockIdentifier, depth: 3) {
                    clock = Clock(element: found, frame: candidates[i].frame)
                }
                return Slot(slot: MenuBarSlot(minX: candidates[i].frame.minX, width: candidates[i].frame.width), owner: pid, isDrawers: pid == ownPID)
            }
            return Display(frame: windowFrame, slots: slots, clock: clock)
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
    /// `shouldContinue` is asked between windows and slots; when it says no, the walk stops
    /// and returns what it has (the caller should discard it).
    static func clocks(shouldContinue: () -> Bool = { true }) -> [Clock] {
        Perf.interval("clocks") { readClocks(shouldContinue) }
    }

    private static func readClocks(_ shouldContinue: () -> Bool) -> [Clock] {
        log.debug("menu bar walk: clocks")
        guard let agent = NSRunningApplication.runningApplications(withBundleIdentifier: agentBundleID).first else { return [] }
        let element = AXUIElementCreateApplication(agent.processIdentifier)
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        var seen: [CGRect] = []
        var found: [Clock] = []
        for window in read(element, [kAXChildrenAttribute]).children {
            guard shouldContinue() else { return found }
            let windowAttributes = read(window, [kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute])
            guard let windowFrame = windowAttributes.frame, !seen.contains(windowFrame) else { continue }
            seen.append(windowFrame)
            for slot in windowAttributes.children {
                guard shouldContinue() else { return found }
                let slotAttributes = read(slot, [kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute, kAXIdentifierAttribute])
                guard let slotFrame = slotAttributes.frame,
                      let clock = descendant(of: slot, attributes: slotAttributes, identifier: clockIdentifier, depth: 3) else { continue }
                found.append(Clock(element: clock, frame: slotFrame))
                break
            }
        }
        return found
    }

    /// Whether Notification Center's panel is on screen. A persistent banner also keeps a
    /// display-sized window on screen, so the window alone isn't enough: the list inside
    /// it holds only alert stacks while just a banner shows (`isBannerOnly`).
    static var notificationCenterIsOpen: Bool {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        let displays = NSScreen.screens.map(\.frame.size)
        let hasWindow = windows.contains { window in
            guard let bounds = (window[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0 as CFDictionary) }) else { return false }
            return isNotificationCenterPanel(owner: window[kCGWindowOwnerName as String] as? String, size: bounds.size, displaySizes: displays)
        }
        return hasWindow && !isBannerOnly(listItems: notificationListItems())
    }

    private static let notificationCenterBundleID = "com.apple.notificationcenterui"
    private static let notificationListIdentifier = "AXNotificationListItems"

    /// The kinds (subrole, else role) of what Notification Center's list holds, read
    /// through Accessibility. Empty if it can't be read, which counts as the panel.
    private static func notificationListItems() -> [String] {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: notificationCenterBundleID).first else { return [] }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        let top = read(element, [kAXChildrenAttribute])
        for window in top.children {
            let attributes = read(window, [kAXChildrenAttribute, kAXIdentifierAttribute])
            if let list = descendant(of: window, attributes: attributes, identifier: notificationListIdentifier, depth: 5) {
                return read(list, [kAXChildrenAttribute]).children.map {
                    let child = read($0, [kAXRoleAttribute, kAXSubroleAttribute])
                    return child.subrole ?? child.role ?? ""
                }
            }
        }
        return []
    }

    private static func descendant(of element: AXUIElement, attributes: Attributes, identifier: String, depth: Int) -> AXUIElement? {
        if attributes.identifier == identifier { return element }
        guard depth > 0 else { return nil }
        for child in attributes.children {
            let childAttributes = read(child, [kAXChildrenAttribute, kAXIdentifierAttribute])
            if let match = descendant(of: child, attributes: childAttributes, identifier: identifier, depth: depth - 1) { return match }
        }
        return nil
    }

    // MARK: - Accessibility helpers

    /// What one element gives back from a batched read. Anything that failed to read is nil
    /// (or empty, for children).
    struct Attributes {
        var frame: CGRect?
        var role: String?
        var identifier: String?
        var subrole: String?
        var children: [AXUIElement] = []
    }

    private static let defaultAttributes = [kAXPositionAttribute, kAXSizeAttribute, kAXRoleAttribute, kAXChildrenAttribute]

    /// Reads several attributes with one call (not one round trip each). Option 0 means a
    /// failed attribute doesn't stop the rest; it comes back as an `AXValue` of type
    /// `.axError`, which reads as missing. Position and size are only used together.
    private static func read(_ element: AXUIElement, _ attributes: [String] = defaultAttributes) -> Attributes {
        var raw: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, attributes as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &raw) == .success,
              let values = raw as? [AnyObject], values.count == attributes.count else { return Attributes() }
        var origin: CGPoint?
        var size: CGSize?
        var result = Attributes()
        for (attribute, value) in zip(attributes, values) {
            // A failed attribute is an AXValue of type .axError.
            if CFGetTypeID(value) == AXValueGetTypeID(), AXValueGetType(value as! AXValue) == .axError { continue }
            switch attribute {
            case kAXPositionAttribute:
                var point = CGPoint.zero
                if CFGetTypeID(value) == AXValueGetTypeID(), AXValueGetValue(value as! AXValue, .cgPoint, &point) { origin = point }
            case kAXSizeAttribute:
                var extent = CGSize.zero
                if CFGetTypeID(value) == AXValueGetTypeID(), AXValueGetValue(value as! AXValue, .cgSize, &extent) { size = extent }
            case kAXRoleAttribute: result.role = value as? String
            case kAXIdentifierAttribute: result.identifier = value as? String
            case kAXSubroleAttribute: result.subrole = value as? String
            case kAXChildrenAttribute: result.children = (value as? [AXUIElement]) ?? []
            default: break
            }
        }
        result.frame = assembledFrame(origin: origin, size: size)
        return result
    }
}
