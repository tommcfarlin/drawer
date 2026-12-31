import AppKit

/// Whether the drawer is open (its icons showing) or closed (its icons hidden).
enum DrawerState: String {
    case open
    case closed

    var toggled: DrawerState { self == .open ? .closed : .open }

    /// The front (the shut drawer) only exists while closed.
    var showsFront: Bool { self == .closed }

    /// The menu command for what clicking the drawer will do next.
    var menuActionTitle: String {
        self == .open ? String(localized: "Close Drawer") : String(localized: "Open Drawer")
    }
}

/// Drawer's three menu bar items.
enum DrawerPart: CaseIterable {
    case handle
    case wall
    case front
}

/// Each part gets its own VoiceOver name, so the two brackets don't sound identical.
func accessibilityLabel(for part: DrawerPart) -> String {
    switch part {
    case .handle: return String(localized: "Drawer, left edge")
    case .wall: return String(localized: "Drawer, right edge")
    case .front: return String(localized: "Closed drawer")
    }
}

/// What activating any part will do next.
func accessibilityHelp(for state: DrawerState) -> String {
    state == .open
        ? String(localized: "Click to close the drawer.")
        : String(localized: "Click to open the drawer.")
}

/// The bracket images' size in points.
let bracketSize = CGSize(width: 7, height: 16)

/// The filled rectangles that make up `[` (or `]` when `opening` is false), in points,
/// with every edge on a whole device pixel at the given backing scale so the strokes
/// stay crisp on non-Retina displays. The stroke is 2pt on Retina (4px) and 2px at 1x,
/// as heavy as the strokes of the system's own menu bar icons.
func bracketRects(opening: Bool, scale: CGFloat) -> [CGRect] {
    let px = { (points: CGFloat) in (points * scale).rounded() }
    let width = px(bracketSize.width)
    let height = px(bracketSize.height)
    let stroke = max(1, (2 * scale - 0.25).rounded())
    let inset = px(0.5)
    let armEnd = px(6)

    // Built for `[` in device pixels, then mirrored for `]`.
    var rects = [
        CGRect(x: inset, y: inset, width: stroke, height: height - 2 * inset),           // spine
        CGRect(x: inset, y: height - inset - stroke, width: armEnd - inset, height: stroke), // top arm
        CGRect(x: inset, y: inset, width: armEnd - inset, height: stroke),               // bottom arm
    ]
    if !opening {
        rects = rects.map { CGRect(x: width - $0.maxX, y: $0.minY, width: $0.width, height: $0.height) }
    }
    return rects.map {
        CGRect(x: $0.minX / scale, y: $0.minY / scale, width: $0.width / scale, height: $0.height / scale)
    }
}

/// SF Symbol shown by the front while the drawer is closed.
let closedSymbolName = "archivebox"

/// Wide enough to push the wall, the handle, and everything between them off any display.
/// macOS moves an item this wide entirely off-screen, which is why the shut drawer
/// is drawn by a separate front item.
let wallClosedLength: CGFloat = 10_000

func wallLength(for state: DrawerState) -> CGFloat {
    state == .closed ? wallClosedLength : NSStatusItem.variableLength
}

/// The menu bar orders items by a saved "preferred position": the distance from the
/// screen's right edge to the item's right edge, larger meaning further left.
func preferredPosition(itemMaxX: CGFloat, screenMaxX: CGFloat) -> CGFloat {
    screenMaxX - itemMaxX
}

/// Just under the wall's preferred position puts the front immediately right of it.
func frontPreferredPosition(wallPosition: CGFloat) -> CGFloat {
    wallPosition - 1
}

/// At launch, before anything can be measured, the front's position comes from the
/// wall's saved one, if there is one.
func seededFrontPosition(savedWallPosition: Double?) -> Double? {
    savedWallPosition.map { Double(frontPreferredPosition(wallPosition: CGFloat($0))) }
}

/// The apps to hide when the drawer closes on macOS 27. A close you ask for hides what is
/// between the brackets now. Restoring a closed drawer at launch also keeps the apps that
/// were hidden last time, because login-item apps may not have started yet and so are
/// not between the brackets.
func hiddenAppsOnClose(inDrawer: [String], saved: [String], restoring: Bool) -> Set<String> {
    restoring ? Set(inDrawer).union(saved) : Set(inDrawer)
}

/// What to write to the saved hidden-apps list after a close, or nil to leave it alone.
/// Never replaces the list from an untrusted layout (see `chooseDisplay`). A close at
/// launch never writes an empty list over a saved one. A trusted close you ask for may
/// shrink the list, or empty it: that is your choice of what to hide.
func hiddenAppsToSave(new: Set<String>, saved: [String], trusted: Bool, restoring: Bool) -> Set<String>? {
    guard trusted else { return nil }
    if restoring, new.isEmpty, !saved.isEmpty { return nil }
    return new
}

/// Whether to delete the saved hidden-apps list when the menu bar is set to a state.
/// Only an open you ask for forgets it: Drawer's own opens at launch (a refused restore,
/// a menu bar that never settled, no Accessibility) must keep it for the next launch.
func shouldForgetHiddenApps(newState: DrawerState, userInitiated: Bool) -> Bool {
    newState == .open && userInitiated
}

/// The handle's position to put back at launch. The menu bar forgets the position of
/// an item it remembers as hidden (macOS 27 hides the handle while closed), so Drawer
/// keeps its own copy and uses it only when the menu bar has none.
func handleSeedPosition(current: Double?, backup: Double?) -> Double? {
    current ?? backup
}

/// A name for the current display setup: each display's size in points (`WxH`, plus `b`
/// when built in), sorted and joined with commas. Display IDs aren't used (they can change
/// after a reboot or a different dock port), nor is the backing scale. Two external
/// displays of the same size look the same, which is accepted.
func displaySignature(screens: [(width: Int, height: Int, isBuiltIn: Bool)]) -> String {
    screens.map { "\($0.width)x\($0.height)" + ($0.isBuiltIn ? "b" : "") }.sorted().joined(separator: ",")
}

enum HandleSeed: Equatable { case keep, set(Double) }

/// What to do with the menu bar's saved handle position at launch. A setup with a saved
/// position overwrites whatever the (global) menu bar key holds, so undocking puts `[`
/// back where it was for that setup. An unknown setup is left alone.
func handleSeed(signature: String, map: [String: Double], current: Double?) -> HandleSeed {
    guard let saved = map[signature] else { return .keep }
    return .set(saved)
}

/// Whether to copy the handle's position into the per-setup backup. Only a position the
/// menu bar itself saved, read while the layout was trusted (see `chooseDisplay`); a
/// position worked out from the handle's frame might come from a bad layout.
func shouldBackUp(trusted: Bool, derivedFromFrame: Bool) -> Bool {
    trusted && !derivedFromFrame
}

/// Moves the old single backup into the map, for the current setup only, and never over
/// an entry that already exists.
func migratedHandleBackups(old: Double?, signature: String, map: [String: Double]) -> [String: Double] {
    guard let old, map[signature] == nil else { return map }
    var result = map
    result[signature] = old
    return result
}

/// How often, and for how long, to look again when a close can't find the brackets.
let closeRetryInterval: TimeInterval = 0.1
let closeRetryWindow: TimeInterval = 1.0

/// Right after an open, the menu bar may not list the brackets yet. A close that can't
/// find them then looks again for a moment before it refuses; a lasting miss still refuses.
func shouldRetryClose(refusal: CloseRefusal?, sinceOpen: TimeInterval?, retriedFor: TimeInterval) -> Bool {
    guard refusal == .notFound, let sinceOpen, sinceOpen < 2, retriedFor < closeRetryWindow else { return false }
    return true
}

/// Whether the menu bar is showing where the clock is. `menuBarFrames` are the menu bar
/// windows from the window list. When it can't tell (none found), it says yes, so a
/// click on the clock is never ignored by mistake.
func menuBarCovers(_ clock: CGRect, menuBarFrames: [CGRect]) -> Bool {
    menuBarFrames.isEmpty || menuBarFrames.contains { $0.intersects(clock) }
}

/// Whether a window is Notification Center's panel: it's owned by Notification Center
/// and covers a whole display. A banner that stays on screen keeps such a window too (see `isBannerOnly`). The window's layer changes between
/// macOS versions (21, then 23), so it isn't checked.
func isNotificationCenterPanel(owner: String?, size: CGSize, displaySizes: [CGSize]) -> Bool {
    owner == "Notification Center"
        && displaySizes.contains { size.width >= $0.width && size.height >= $0.height }
}

/// Whether Notification Center's list holds only alert stacks, which is all it shows while
/// just a banner is on screen. The open panel adds a heading, buttons and banner groups.
/// An empty or unreadable list isn't banner-only, so it counts as the panel.
func isBannerOnly(listItems: [String]) -> Bool {
    !listItems.isEmpty && listItems.allSatisfy { $0 == "AXNotificationCenterAlertStack" }
}

/// Whether the launch restore should still run. It waits for the menu bar to settle, and
/// if you opened or closed the drawer in the meantime, your change wins.
func shouldContinueRestore(startedAtChange: Int, nowAtChange: Int) -> Bool {
    startedAtChange == nowAtChange
}

/// Whether a reopen after a failed hide gets a menu that explains it. Only a close the
/// user just made does; a failed refresh hours later would be a surprise with no cause.
func shouldExplainReopen(lastChangeWasUserInitiated: Bool, causedByUserChange: Bool) -> Bool {
    lastChangeWasUserInitiated && causedByUserChange
}

// MARK: - Bounce

/// Whether the icon bounces. It never does when macOS Reduce Motion is on, and it does
/// not when the user turned Drawer's animations off.
func shouldAnimate(reduceMotion: Bool, userDisabled: Bool) -> Bool {
    !reduceMotion && !userDisabled
}

/// How long the drawer icon's bounce lasts after opening or closing.
let bounceDuration: TimeInterval = 0.35

/// Scale keyframes for the `]` bounce: a quick squash, a small overshoot, then rest,
/// approximating SF Symbols' bounce (which only works on symbol images).
let bounceScales: [CGFloat] = [1, 0.82, 1.1, 1]
let bounceKeyTimes: [Double] = [0, 0.3, 0.7, 1]

/// Closing only makes sense when the handle is left of the wall.
/// If either position is unknown, don't close.
func canClose(handleMinX: CGFloat?, wallMinX: CGFloat?) -> Bool {
    guard let h = handleMinX, let w = wallMinX else { return false }
    return h < w
}

/// Why a close was refused: the brackets are in the wrong order, or Drawer couldn't
/// find where they are. The two need different messages.
enum CloseRefusal: Equatable { case misplaced, notFound, crowded }

/// `handleClear` and `wallClear` say whether each bracket has a slot of its own in the
/// menu bar. A bracket stacked under other icons (beside the notch) makes every x
/// position meaningless, so `.crowded` outranks `.misplaced`. Both default to true,
/// which is what macOS 26 (no slot data) uses.
func closeRefusal(handleMinX: CGFloat?, wallMinX: CGFloat?, handleClear: Bool = true, wallClear: Bool = true) -> CloseRefusal? {
    guard handleMinX != nil, wallMinX != nil else { return .notFound }
    guard handleClear, wallClear else { return .crowded }
    return canClose(handleMinX: handleMinX, wallMinX: wallMinX) ? nil : .misplaced
}

/// What Drawer's menu says when it explains a refusal: dimmed lines, and optionally an
/// enabled item that opens a help page.
struct MenuNotice: Equatable {
    var lines: [String]
    var help: (title: String, url: URL)?

    init(_ line: String) { lines = [line] }
    init(lines: [String], help: (title: String, url: URL)? = nil) { self.lines = lines; self.help = help }

    static func == (lhs: MenuNotice, rhs: MenuNotice) -> Bool {
        lhs.lines == rhs.lines && lhs.help?.title == rhs.help?.title && lhs.help?.url == rhs.help?.url
    }
}

/// Where the help page for a crowded menu bar lives.
let crowdedHelpURL = URL(string: "https://pressware.co/apps/drawer/menu-bar-full.html")!

/// The explanation for `.crowded`: what's wrong, what to do, and where to read more.
func crowdedNotice() -> MenuNotice {
    MenuNotice(
        lines: [
            String(localized: "Not Enough Room in the Menu Bar"),
            String(localized: "Quit Some Apps, Then Try Again"),
        ],
        help: (String(localized: "Why Can't I Close the Drawer…"), crowdedHelpURL)
    )
}

/// Whether a refused close also beeps. A crowded bar is explained in the menu, so a beep
/// on top would only be noise; the other refusals keep it.
func shouldBeepOnRefusal(_ refusal: CloseRefusal) -> Bool {
    refusal != .crowded
}

/// Which display's menu bar to read the drawer from. The first display where both
/// brackets are clear wins and is trusted; otherwise the first one with the wall is
/// returned untrusted (its layout may be stacked); otherwise nil.
func chooseDisplay(_ candidates: [(hasWall: Bool, bothClear: Bool)]) -> (index: Int, trusted: Bool)? {
    if let i = candidates.firstIndex(where: \.bothClear) { return (i, true) }
    if let i = candidates.firstIndex(where: \.hasWall) { return (i, false) }
    return nil
}

/// A frame from the two Accessibility values read together. Nil when either is missing
/// (the read failed for that attribute) or the width is 0, so such an element is skipped.
func assembledFrame(origin: CGPoint?, size: CGSize?) -> CGRect? {
    guard let origin, let size, size.width > 0 else { return nil }
    return CGRect(origin: origin, size: size)
}

/// One slot per distinct frame. macOS 27.0 lists a plain element and a group with the
/// same frame; macOS 27.2 lists a single group, with a role. Returns the index to keep
/// for each frame (in order), preferring the element with no role.
func slotIndicesToKeep(frames: [CGRect], hasNoRole: [Bool]) -> [Int] {
    var kept: [(frame: CGRect, index: Int)] = []
    for (i, frame) in frames.enumerated() {
        if let k = kept.firstIndex(where: { $0.frame == frame }) {
            if hasNoRole[i], !hasNoRole[kept[k].index] { kept[k].index = i }
        } else {
            kept.append((frame, i))
        }
    }
    return kept.map(\.index)
}

/// Whether a status item's window has a real on-screen position yet.
/// While the menu bar is still laying out, frames can be empty or off every screen.
/// `isOnScreen` is the window list's flag, when it is known: beside a notch, an item can
/// keep a frame inside the screen while it sits behind the notch, and is not on screen.
func isPlaced(_ frame: CGRect, on screens: [CGRect], isOnScreen: Bool? = nil) -> Bool {
    guard frame.width > 0, frame.height > 0 else { return false }
    if isOnScreen == false { return false }
    return screens.contains { $0.contains(frame) }
}

/// Whether the remembered notch fit needs writing to `UserDefaults`: only when the
/// value or the display signature differs from what is stored. `newVisible` is nil when
/// the key should be absent.
func shouldWriteNotchDefaults(storedVisible: Int?, storedDisplays: String?, newVisible: Int?, newDisplays: String) -> Bool {
    storedVisible != newVisible || storedDisplays != newDisplays
}

/// What a press on a drawer item should do.
enum ClickAction: Equatable {
    case toggle
    case showMenu
}

/// Only a right-click, or a Control-click, shows the menu. Anything else, including
/// a press from VoiceOver or the keyboard that has no mouse event, toggles the drawer.
func clickAction(eventType: NSEvent.EventType?, modifiers: NSEvent.ModifierFlags) -> ClickAction {
    switch eventType {
    case .rightMouseUp:
        return .showMenu
    case .leftMouseUp where modifiers.contains(.control):
        return .showMenu
    default:
        return .toggle
    }
}

/// A user asking for the state the drawer is already in (for example, opening Drawer
/// again while it's open) changes nothing. Launch restores always apply, because the
/// items start in a provisional layout.
func isNoOp(current: DrawerState, requested: DrawerState, userInitiated: Bool) -> Bool {
    userInitiated && current == requested
}

/// Default for first launch (or an unrecognized saved value) is open.
func restoredState(from rawValue: String?) -> DrawerState {
    rawValue.flatMap(DrawerState.init(rawValue:)) ?? .open
}

// MARK: - Notch

/// A status item window on one display, as the window list reports it.
struct MenuBarWindow: Equatable {
    let minX: CGFloat
    let width: CGFloat
    let isOnScreen: Bool
}

/// How the notch affects the drawer on one display.
enum NotchFit: Equatable {
    /// Nothing of Drawer's is hidden (or there's nothing to say).
    case allFit
    /// The handle and some drawer icons are hidden; `visible` drawer icons still fit.
    case drawerPartlyHidden(visible: Int)
    /// Even the drawer's right edge (or, when closed, the archive box) is hidden.
    case outsideDoesNotFit
}

/// Each display's copy of the menu bar may place an item up to about 2pt differently.
let notchTolerance: CGFloat = 3

/// Items sit the same distance from the right edge on every display's menu bar copy.
func offsetFromRightEdge(itemMinX: CGFloat, screenMaxX: CGFloat) -> CGFloat {
    screenMaxX - itemMinX
}

func minX(atOffsetFromRightEdge offset: CGFloat, screenMaxX: CGFloat) -> CGFloat {
    screenMaxX - offset
}

/// Measures the drawer against one notched display's status item windows. The menu bar
/// hides overflow from the left, so what's visible is always a rightmost run: if the
/// handle is hidden, every on-screen window left of the wall is a drawer icon.
///
/// - Parameters:
///   - handleMinX: where `[` sits on this display, or nil when the drawer is closed.
///   - wallMinX: where `]` sits on this display, or the archive box when closed.
func notchFit(items: [MenuBarWindow], handleMinX: CGFloat?, wallMinX: CGFloat?, tolerance: CGFloat = notchTolerance) -> NotchFit {
    guard let wallMinX else { return .allFit }
    let onScreen = items.filter(\.isOnScreen)
    func isShowing(_ x: CGFloat) -> Bool { onScreen.contains { abs($0.minX - x) <= tolerance } }

    guard isShowing(wallMinX) else { return .outsideDoesNotFit }
    guard let handleMinX, !isShowing(handleMinX) else { return .allFit }
    return .drawerPartlyHidden(visible: onScreen.filter { $0.minX < wallMinX - tolerance }.count)
}

/// The most serious of several displays' results.
func worst(_ fits: [NotchFit]) -> NotchFit {
    if fits.contains(.outsideDoesNotFit) { return .outsideDoesNotFit }
    let partly = fits.compactMap { fit -> Int? in
        if case let .drawerPartlyHidden(visible) = fit { return visible }
        return nil
    }
    return partly.min().map { .drawerPartlyHidden(visible: $0) } ?? .allFit
}

/// Dimmed lines for Drawer's menu (and, first line only, the tooltip) explaining what
/// the notch is hiding. Empty when there's nothing to say. While the drawer is closed,
/// the partly-hidden hint describes the open drawer (from the last measurement).
func notchHint(for fit: NotchFit, drawerIsOpen: Bool = true) -> [String] {
    switch fit {
    case .allFit:
        return []
    case let .drawerPartlyHidden(visible):
        if drawerIsOpen {
            let count: String
            switch visible {
            case 0: count = String(localized: "No Drawer Icons Fit Beside the Notch")
            case 1: count = String(localized: "Only the Icon Nearest ] Fits Beside the Notch")
            default: count = String(localized: "Only the \(visible) Icons Nearest ] Fit Beside the Notch")
            }
            return [count, String(localized: "⌘-Drag Your Favorites Next to ]")]
        }
        let count: String
        switch visible {
        case 0: count = String(localized: "When Open, No Drawer Icons Fit Beside the Notch")
        case 1: count = String(localized: "When Open, Only the Icon Nearest ] Fits Beside the Notch")
        default: count = String(localized: "When Open, Only the \(visible) Icons Nearest ] Fit Beside the Notch")
        }
        return [count, String(localized: "Open the Drawer and ⌘-Drag Your Favorites Next to ]")]
    case .outsideDoesNotFit:
        return [
            String(localized: "Too Many Icons Outside the Drawer to Fit Beside the Notch"),
            String(localized: "⌘-Drag Some Icons Into the Drawer"),
        ]
    }
}

/// Which notch result to explain. Only when a notched display is present. The
/// outside-doesn't-fit warning always wins; otherwise an open drawer uses the current
/// measurement and a closed one uses the last measurement taken while open (a closed
/// drawer's icons are off-screen, so they can't be measured). `current` is nil when
/// Drawer's items haven't been laid out yet; then the last open measurement stands in.
func notchFitToExplain(hasNotch: Bool, state: DrawerState, current: NotchFit?, lastOpen: NotchFit?) -> NotchFit {
    guard hasNotch else { return .allFit }
    if current == .outsideDoesNotFit { return .outsideDoesNotFit }
    if state == .open, let current { return current }
    return lastOpen ?? .allFit
}

// MARK: - Allowlist (macOS 27)

/// From macOS 27, the menu bar no longer pushes items off-screen: an item wider than
/// about half its display is dropped instead, and stretching anything narrower slides
/// every icon across the bar. So Drawer hides the drawer's apps with the menu bar's
/// allowlist: apps left off it simply aren't drawn, and the rest close up to the right.
func usesMenuBarAllowlist(majorVersion: Int) -> Bool {
    majorVersion >= 27
}

/// One status item's slot in a display's menu bar, from the Accessibility tree.
struct MenuBarSlot: Equatable {
    let minX: CGFloat
    let width: CGFloat

    var maxX: CGFloat { minX + width }
}

/// Whether a slot is in the menu bar itself. Icons that don't fit (beside the notch, say)
/// go into the system's overflow menu and keep a slot, stacked on top of each other.
func isClear(_ slot: MenuBarSlot, of others: [MenuBarSlot], tolerance: CGFloat = 2) -> Bool {
    !others.contains { min(slot.maxX, $0.maxX) - max(slot.minX, $0.minX) > tolerance }
}

/// How many slots are stacked on top of another (overlapping by more than `isClear`'s
/// tolerance): the icons macOS 27 piles up beside the notch when the menu bar is too full.
func stackedSlotCount(_ slots: [MenuBarSlot]) -> Int {
    slots.indices.filter { i in
        !isClear(slots[i], of: slots.enumerated().filter { $0.offset != i }.map(\.element))
    }.count
}

/// Dimmed lines for Drawer's menu (and, first line only, the tooltip) on macOS 27 when
/// the last close read found stacked icons. Empty for 0. Dropped icons have no slot and
/// stacked ones can't be named, so it never says which. While closed, it describes the
/// open drawer.
func crowdedHint(stackedCount: Int, drawerIsOpen: Bool) -> [String] {
    guard stackedCount > 0 else { return [] }
    if drawerIsOpen {
        return [
            String(localized: "Some Icons Are Stacked Under the Notch"),
            String(localized: "Quit Apps You Don't Need, or ⌘-Drag Some Icons Into the Drawer"),
        ]
    }
    return [
        String(localized: "When Open, Some Icons Stack Under the Notch"),
        String(localized: "Quit Apps You Don't Need, or ⌘-Drag Some Icons Into the Drawer"),
    ]
}

/// macOS 27's Accessibility tree doesn't say which of Drawer's slots is which, so each
/// item is told apart by width: AppKit reports its items' widths correctly even when
/// their positions come from another display's copy. Nil unless exactly one matches.
func uniqueSlot(width: CGFloat, among slots: [MenuBarSlot], tolerance: CGFloat = 1) -> MenuBarSlot? {
    let matches = slots.filter { abs($0.width - width) <= tolerance }
    return matches.count == 1 ? matches[0] : nil
}

/// On macOS 27 the handle is this much longer than its image, so its slot is wider than
/// the wall's and the two can be told apart. Even, so the image stays on whole points.
let handleExtraLength: CGFloat = 2

/// The owners of every slot between the handle and the wall, in order, each once.
func owners<Owner: Hashable>(between handle: MenuBarSlot, and wall: MenuBarSlot, in slots: [(slot: MenuBarSlot, owner: Owner)]) -> [Owner] {
    var seen = Set<Owner>()
    return slots
        .filter { $0.slot.minX >= handle.maxX - 1 && $0.slot.maxX <= wall.minX + 1 }
        .sorted { $0.slot.minX < $1.slot.minX }
        .compactMap { seen.insert($0.owner).inserted ? $0.owner : nil }
}

/// Every running app may draw its icons except the ones in the drawer. Apps that launch
/// later are added as they launch, so a new app's icon still shows.
func allowedApps(running: [String], hidden: Set<String>) -> [String] {
    var seen = Set<String>()
    return running.filter { !hidden.contains($0) && seen.insert($0).inserted }
}

/// The apps to allow on a refresh: every running app outside the drawer, plus the apps
/// already allowed (they may have quit and will start again). So a helper that restarts
/// never needs a new assertion. Hidden apps are never allowed.
func allowedAppsOnRefresh(previous: Set<String>, running: [String], hidden: Set<String>) -> [String] {
    let current = allowedApps(running: running, hidden: hidden)
    let carried = previous.subtracting(hidden).subtracting(current).sorted()
    return current + carried
}

/// Whether a running app outside the drawer is missing from the allowlist, so the
/// assertion has to be replaced. Apps that quit can stay on it; they draw nothing.
func allowlistNeedsRefresh(allowed: Set<String>, running: [String], hidden: Set<String>) -> Bool {
    running.contains { !hidden.contains($0) && !allowed.contains($0) }
}

/// Whether the clocks must be looked up with their own menu bar walk. A close's read
/// already finds them (one per display); walk again only when it didn't read them all,
/// when nothing was read, or when the displays changed.
func shouldWalkForClocks(cached: Int, displays: Int, displaysChanged: Bool) -> Bool {
    displaysChanged || displays == 0 || cached < displays
}

enum DebounceDecision: Equatable { case wait, fire }

/// A trailing debounce with a ceiling: fire once events have been quiet for `delay`, or
/// once the first one has waited `maxWait`, so a steady stream can't postpone it forever.
func debounceDecision(sinceFirstEvent: TimeInterval, sinceLastEvent: TimeInterval, delay: TimeInterval = 0.4, maxWait: TimeInterval = 2) -> DebounceDecision {
    sinceLastEvent >= delay || sinceFirstEvent >= maxWait ? .fire : .wait
}

/// Whether a running clock lookup should stop and be thrown away: someone is waiting on a
/// close or restore read, or the result is already stale because the displays changed.
func shouldAbandonClockRefresh(closeOrRestoreQueued: Bool, displaysChangedSince: Bool) -> Bool {
    closeOrRestoreQueued || displaysChangedSince
}

// MARK: - Notification Center pass-through (macOS 27)

/// While the drawer is closed on macOS 27, the menu bar allowlist blocks Notification
/// Center. A click on the clock releases the allowlist, opens Notification Center, and
/// the allowlist comes back once Notification Center closes.
enum PassThroughPhase: Equatable {
    /// Nothing passed through; the allowlist is held while the drawer is closed.
    case idle
    /// The allowlist was released and the clock pressed; Notification Center hasn't
    /// appeared yet.
    case waiting(elapsed: TimeInterval)
    /// Notification Center is open.
    case open
}

enum PassThroughStep: Equatable {
    case keepWatching(PassThroughPhase)
    /// Notification Center closed (or never opened): hide the drawer's icons again.
    case restore
}

/// How long to wait for Notification Center to appear before giving up.
let passThroughOpenTimeout: TimeInterval = 3

/// The block on Notification Center lifts a moment after the allowlist is released: a
/// press within about 50 ms is ignored, and one after 100 ms works (measured on macOS
/// 27.0.1). Press after three times that.
let passThroughPressDelay: TimeInterval = 0.3

/// If Notification Center hasn't appeared this long after the first press actually ran,
/// press once more. A press that works shows it within about 0.3 s, so this can't close
/// it again. The time counts from the press, not from the click: the press can run late
/// when the menu bar is busy.
let passThroughRetryAfter: TimeInterval = 1.2

/// Whether to press the clock a second time while waiting for Notification Center.
/// `sincePress` is the time since the first press ran, or nil if it has not run yet.
func shouldRetryPress(_ phase: PassThroughPhase, sincePress: TimeInterval?, alreadyRetried: Bool) -> Bool {
    guard !alreadyRetried, case .waiting = phase, let sincePress else { return false }
    return sincePress >= passThroughRetryAfter
}

/// One tick of watching Notification Center after the allowlist is released.
func passThroughStep(_ phase: PassThroughPhase, notificationCenterOpen: Bool, interval: TimeInterval) -> PassThroughStep {
    switch phase {
    case .idle:
        return .keepWatching(.idle)
    case let .waiting(elapsed):
        if notificationCenterOpen { return .keepWatching(.open) }
        let total = elapsed + interval
        return total >= passThroughOpenTimeout ? .restore : .keepWatching(.waiting(elapsed: total))
    case .open:
        return notificationCenterOpen ? .keepWatching(.open) : .restore
    }
}

/// Only a click on the clock, while the drawer is closed with the allowlist held and
/// nothing is already passing through, opens Notification Center this way.
func shouldPassThrough(state: DrawerState, usesAllowlist: Bool, phase: PassThroughPhase, clickIsOnClock: Bool) -> Bool {
    usesAllowlist && state == .closed && phase == .idle && clickIsOnClock
}

/// AppKit puts the screen origin at the bottom-left of the main display;
/// Accessibility and the window list put it at the top-left.
func topLeftPoint(fromAppKit point: CGPoint, mainDisplayMaxY: CGFloat) -> CGPoint {
    CGPoint(x: point.x, y: mainDisplayMaxY - point.y)
}

func isClockClick(at point: CGPoint, clockFrames: [CGRect]) -> Bool {
    clockFrames.contains { $0.contains(point) }
}
