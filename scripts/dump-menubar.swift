#!/usr/bin/env swift
// Read-only dump of every display's menu bar slots, from MenuBarAgent's Accessibility
// tree (macOS 27). Plain text, sorted, so two dumps can be diffed:
//
//   swift scripts/dump-menubar.swift > before.txt
//   swift scripts/dump-menubar.swift > after.txt
//   diff before.txt after.txt
//
// Run it from a terminal that has Accessibility access. It reads only; it never
// clicks, presses or moves the mouse.
import AppKit

let agentBundleID = "com.apple.MenuBarAgent"

func value<T>(_ element: AXUIElement, _ attribute: String) -> T? {
    var out: AnyObject?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &out) == .success else { return nil }
    return out as? T
}

func children(_ element: AXUIElement) -> [AXUIElement] { value(element, kAXChildrenAttribute) ?? [] }

func frame(_ element: AXUIElement) -> CGRect? {
    guard let position: AXValue = value(element, kAXPositionAttribute),
          let size: AXValue = value(element, kAXSizeAttribute) else { return nil }
    var origin = CGPoint.zero
    var extent = CGSize.zero
    guard AXValueGetValue(position, .cgPoint, &origin), AXValueGetValue(size, .cgSize, &extent) else { return nil }
    return CGRect(origin: origin, size: extent)
}

func fmt(_ number: CGFloat) -> String { String(format: "%.1f", Double(number)) }

guard AXIsProcessTrusted() else {
    FileHandle.standardError.write(Data("This terminal needs Accessibility access (System Settings → Privacy & Security → Accessibility).\n".utf8))
    exit(1)
}
guard let agent = NSRunningApplication.runningApplications(withBundleIdentifier: agentBundleID).first else {
    FileHandle.standardError.write(Data("MenuBarAgent isn't running (macOS 27 only).\n".utf8))
    exit(1)
}

let root = AXUIElementCreateApplication(agent.processIdentifier)
AXUIElementSetMessagingTimeout(root, 1.0)

var seenWindows: [CGRect] = []
var windows: [(frame: CGRect, element: AXUIElement)] = []
for window in children(root) {
    guard let f = frame(window), f.width > 0, !seenWindows.contains(f) else { continue }
    seenWindows.append(f)
    windows.append((f, window))
}
windows.sort { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }

for (index, window) in windows.enumerated() {
    print("display \(index) frame x=\(fmt(window.frame.minX)) y=\(fmt(window.frame.minY)) w=\(fmt(window.frame.width)) h=\(fmt(window.frame.height))")
    // Keep one entry per slot frame, preferring the one with a role (27.0 lists each twice).
    var byFrame: [String: (frame: CGRect, role: String, element: AXUIElement)] = [:]
    for slot in children(window.element) {
        guard let f = frame(slot), f.width > 0 else { continue }
        let role: String = value(slot, kAXRoleAttribute) ?? ""
        let key = "\(f.minX),\(f.width)"
        if let existing = byFrame[key], !existing.role.isEmpty || role.isEmpty { continue }
        byFrame[key] = (f, role, slot)
    }
    for slot in byFrame.values.sorted(by: { $0.frame.minX < $1.frame.minX }) {
        var pid: pid_t = 0
        if let host = children(slot.element).first { AXUIElementGetPid(host, &pid) }
        let bundle = pid > 0 ? (NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "?") : "?"
        let identifier: String = value(slot.element, kAXIdentifierAttribute) ?? ""
        print("  minX=\(fmt(slot.frame.minX)) width=\(fmt(slot.frame.width)) pid=\(pid) bundle=\(bundle) role=\(slot.role.isEmpty ? "-" : slot.role) id=\(identifier.isEmpty ? "-" : identifier)")
    }
}
