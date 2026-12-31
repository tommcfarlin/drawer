import AppKit
import QuartzCore
import os

/// Owns Drawer's three menu bar items, left to right: the `[` handle, the `]` wall,
/// and the front.
///
/// Everything between the handle and the wall is in the drawer. On macOS 26, closing
/// stretches the wall so wide that it, the handle, and everything left of it are pushed
/// off-screen; the front, which only exists while closed, then shows an archive box in
/// their place. From macOS 27, closing hides the drawer's apps with the menu bar's
/// allowlist, hides the handle, and the wall itself becomes the archive box.
/// Lets a close or restore read cut a running clock lookup short. Reads still share one
/// serial queue, so two never overlap; the lookup checks the gate between elements.
final class ReadGate: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting = 0
    private var clockGeneration = 0

    /// Runs a user-waited read on the queue, and tells a running clock lookup to stop.
    func enqueueRead(on queue: DispatchQueue, _ work: @escaping () -> Void) {
        lock.lock(); waiting += 1; lock.unlock()
        queue.async(qos: .userInitiated) { [self] in
            lock.lock(); waiting -= 1; lock.unlock()
            work()
        }
    }

    /// Starts a new clock lookup (making any earlier one stale) and returns a check for it.
    func beginClockRefresh() -> (shouldAbandon: () -> Bool, generation: Int) {
        lock.lock(); clockGeneration += 1; let mine = clockGeneration; lock.unlock()
        return ({ [self] in
            lock.lock(); defer { lock.unlock() }
            return shouldAbandonClockRefresh(closeOrRestoreQueued: waiting > 0, displaysChangedSince: clockGeneration != mine)
        }, mine)
    }
}

@MainActor
final class StatusBarController: NSObject {
    private static let stateKey = "drawerState"
    private static let log = Logger(subsystem: "co.pressware.drawer", category: "state")
    private static let restoreInterval: TimeInterval = 0.1
    private static let restoreMaxAttempts = 30
    private static let frontPositionKey = "NSStatusItem Preferred Position DrawerFront"
    private static let wallPositionKey = "NSStatusItem Preferred Position DrawerWall"
    private static let frontVisibilityKey = "NSStatusItem VisibleCC DrawerFront"
    private static let handlePositionKey = "NSStatusItem Preferred Position DrawerHandle"
    private static let handleVisibilityKey = "NSStatusItem VisibleCC DrawerHandle"
    /// Drawer's own copy of the handle's position (see `handleSeedPosition`).
    private static let handleBackupKey = "DrawerHandleSavedPosition"
    /// One copy per display setup: `[displaySignature: position]`. The old single key
    /// above is migrated into the current setup's entry once, then removed.
    private static let handleBackupsKey = "DrawerHandleSavedPositions"
    /// The bundle IDs hidden by the last close (macOS 27), kept across launches.
    private static let hiddenAppsKey = "DrawerHiddenApps"
    private static let animationsOffKey = "DrawerAnimationsOff"
    /// The last notch measurement taken while open, and the displays it was taken on.
    private static let lastOpenVisibleKey = "notchVisibleWhenOpen"
    private static let lastOpenDisplaysKey = "notchDisplays"
    /// How long to wait after a change before measuring the notch.
    private static let notchRefreshDelay: TimeInterval = 0.4
    private static let notchRefreshAttempts = 5
    /// How long to wait after closing before confirming the front is on screen.
    private static let frontCheckDelay: TimeInterval = 0.3

    private let wallImage = StatusBarController.bracket(opening: false)
    private let closedImageValue = StatusBarController.closedImage
    /// Overlays that briefly stand in for the wall's and front's images while they bounce.
    private let wallFace = NSImageView()
    private let frontFace = NSImageView()

    private let handleItem: NSStatusItem
    private let wallItem: NSStatusItem
    private let frontItem: NSStatusItem
    private(set) var state: DrawerState = .open
    /// Explanations are only shown for changes the user asked for, never at launch.
    private var lastChangeWasUserInitiated = false
    /// Counts state changes, so a menu bar read that finishes late can tell it is stale.
    private var changeGeneration = 0
    private var closeReadInFlight = false
    /// When the drawer last opened, so a close right after can look again for the brackets.
    private var lastOpenedAt: Date?
    /// Why the last close was refused, for the menu that explains it.
    private var refusalNotice: MenuNotice?
    /// Whether the close being applied came from a read with both brackets clear. Set by
    /// `finishChange`; false for any path that didn't read the menu bar.
    private var closeIsTrusted = false
    /// How many slots were stacked on the display of the last close read (macOS 27). Kept
    /// in memory only; opening reads nothing, so it stands until the next close read or a
    /// display change.
    private var lastStackedCount = 0

    /// macOS 27 and later: the drawer's apps are hidden with the menu bar's allowlist
    /// (see **Allowlist** below), found with Accessibility.
    private let allowlistMenuBar = usesMenuBarAllowlist(majorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    /// While closed on macOS 27: the apps in the drawer, and the assertion hiding them.
    private var hiddenApps: Set<String> = []
    private var restriction: Any?
    /// The apps the newest assertion allows.
    private var allowedNow: Set<String> = []
    private var runningAppsObservation: NSKeyValueObservation?
    /// A burst of launches (login, an update) is merged into one allowlist refresh.
    private var lastRunningCount = 0
    private var burstFirstEvent: Date?
    private var burstLastEvent: Date?
    private var pendingAllowlistRefresh: DispatchWorkItem?
    private static let allowlistRefreshDelay: TimeInterval = 0.4
    private static let allowlistRefreshMaxWait: TimeInterval = 2
    /// The item whose image is swapped out for a bounce.
    private var bouncingItem: NSStatusItem?
    /// While closed on macOS 27: the allowlist blocks Notification Center, so clicks on
    /// the clock are watched for and passed through (see **Notification Center** below).
    private var clockMonitor: Any?
    private var clocks: [MenuBarLayout.Clock] = []
    /// The clocks, and the number of displays, that the close read just found. Used once
    /// by `startWatchingClock`, so a close needs only one menu bar walk.
    private var closeReadClocks: (clocks: [MenuBarLayout.Clock], displays: Int)?
    private var passThrough: PassThroughPhase = .idle
    private var passThroughTimer: Timer?
    private var passThroughClock: MenuBarLayout.Clock?
    private var passThroughRetried = false
    /// When the first press of this pass-through actually ran.
    private var passThroughPressedAt: Date?
    /// The press waiting on its queue, so opening the drawer can cancel it.
    private var pendingPress: DispatchWorkItem?
    private static let passThroughInterval: TimeInterval = 0.2
    /// Accessibility calls to `MenuBarAgent` can take seconds; keep them off the main thread.
    /// Close and restore reads are waited on, so the queue is user-initiated; the clock
    /// lookup runs on it at `.utility` and steps aside (see `ReadGate`).
    private static let accessibilityQueue = DispatchQueue(label: "co.pressware.drawer.accessibility", qos: .userInitiated)
    private static let readGate = ReadGate()
    /// Clock presses, kept apart so they never wait behind a menu bar lookup.
    private static let pressQueue = DispatchQueue(label: "co.pressware.drawer.press")

    override init() {
        // The front is created before anything can be measured. Without a saved
        // position it would land at the far left of the menu bar, where a closed drawer
        // pushes it off-screen. If the wall has a saved position, seed the front's.
        Self.seedFrontPosition()
        Self.seedHandlePosition()

        // New status items are inserted to the left of existing ones, so create them
        // right to left: front, wall, handle.
        frontItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        frontItem.autosaveName = "DrawerFront"
        // Start visible so the menu bar records the front's spot just right of the
        // wall; it's hidden once launch settles if the drawer is open. Hiding it
        // before it has a spot would bring it back at the far left, off-screen.
        // From macOS 27 the wall stands in for the front, so it's never shown.
        frontItem.isVisible = !allowlistMenuBar

        wallItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        wallItem.autosaveName = "DrawerWall"
        wallItem.isVisible = true

        handleItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        handleItem.autosaveName = "DrawerHandle"
        handleItem.isVisible = true

        super.init()

        for item in [handleItem, wallItem, frontItem] {
            guard let button = item.button else { continue }
            button.target = self
            button.action = #selector(itemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            // VoiceOver can't right-click, so offer the menu as a custom action.
            button.setAccessibilityCustomActions([
                NSAccessibilityCustomAction(name: String(localized: "Show Menu")) { [weak self, weak item] in
                    guard let self, let item else { return false }
                    self.showMenu(from: item)
                    return true
                },
            ])
        }

        handleItem.button?.image = Self.bracket(opening: true)
        if allowlistMenuBar { handleItem.length = bracketSize.width + handleExtraLength }
        wallItem.button?.image = wallImage
        frontItem.button?.image = closedImageValue
        for (face, item) in [(wallFace, wallItem), (frontFace, frontItem)] {
            face.isHidden = true
            face.wantsLayer = true
            // Purely visual; the button already carries the label and help.
            face.setAccessibilityElement(false)
            item.button?.addSubview(face)
        }

        updateLabels()
        restoreSavedState()

        // Plugging in or removing a display changes what fits beside the notch.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.notchRefreshDelay) { self?.refreshNotchTooltip() }
                // Each display's menu bar has its own clock.
                self?.refreshClocks()
                // A stacked-icon count belongs to the displays it was read on.
                self?.lastStackedCount = 0
                self?.updateLabels()
            }
        }
        // The allowlist names the apps that may show icons, so an app launched while
        // the drawer is closed has to be added to it. Menu bar apps are mostly accessory
        // apps, which `didLaunchApplicationNotification` skips; `runningApplications`
        // includes them.
        runningAppsObservation = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.runningAppsChanged() }
            }
        }
    }

    private var parts: [(DrawerPart, NSStatusItem)] {
        [(.handle, handleItem), (.wall, wallItem), (.front, frontItem)]
    }

    /// The menu bar positions its items shortly after launch, reporting placeholder
    /// frames along the way. Wait until all three items sit on a screen and have
    /// stopped moving before restoring, so the close guard sees real positions and
    /// the front has a recorded spot before it's hidden.
    private func restoreSavedState() {
        let saved = restoredState(from: UserDefaults.standard.string(forKey: Self.stateKey))
        // From macOS 27 the front is never in the menu bar.
        let items = allowlistMenuBar ? [handleItem, wallItem] : [handleItem, wallItem, frontItem]
        var previous: [CGRect]?
        var attempts = 0

        let startGeneration = changeGeneration

        func check() {
            attempts += 1
            if allowlistMenuBar {
                // AppKit's frames are unreliable here; the Accessibility tree isn't. Without
                // permission there's nothing to wait for: the drawer can only open.
                guard MenuBarLayout.isTrusted else {
                    setState(.open, userInitiated: false)
                    return
                }
                // The read can take seconds, so it runs off the main thread.
                Self.readGate.enqueueRead(on: Self.accessibilityQueue) {
                    let displays = MenuBarLayout.displays()
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { evaluate(displays) }
                    }
                }
            } else {
                evaluate(nil)
            }
        }

        func evaluate(_ displays: [MenuBarLayout.Display]?) {
            // Someone already opened or closed the drawer while Drawer was waiting.
            guard shouldContinueRestore(startedAtChange: startGeneration, nowAtChange: changeGeneration) else {
                Self.log.notice("Skipping the launch restore: the drawer was changed while Drawer was starting")
                return
            }
            let screens = NSScreen.screens.map(\.frame)
            let frames: [CGRect]
            let placed: Bool
            if let displays {
                let display = displays.first { $0.slot(for: wallItem) != nil }
                let slots = items.compactMap { display?.slot(for: $0) }
                frames = slots.map { CGRect(x: $0.minX, y: 0, width: $0.width, height: 1) }
                placed = frames.count == items.count
            } else {
                frames = items.compactMap { $0.button?.window?.frame }
                placed = frames.count == items.count && frames.allSatisfy { isPlaced($0, on: screens) }
            }

            if placed, frames == previous {
                setState(saved, userInitiated: false) { [weak self] changed in
                    // A refused close still has to put the menu bar in the open state.
                    if !changed, let self {
                        self.lastChangeWasUserInitiated = false
                        self.apply(self.state)
                    }
                }
                return
            }
            guard attempts < Self.restoreMaxAttempts else {
                Self.log.notice("Menu bar items never settled; opening the drawer")
                state = .open
                lastChangeWasUserInitiated = false
                apply(state)
                UserDefaults.standard.set(state.rawValue, forKey: Self.stateKey)
                return
            }
            previous = frames
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.restoreInterval) { check() }
        }

        check()
    }

    /// Returns whether the change happened (or, on macOS 27, whether a close is under way).
    /// Closing is refused if the handle isn't left of the wall. On macOS 27 a close reads
    /// the menu bar through Accessibility, which can take seconds, so that read runs off
    /// the main thread and `completion` reports the final result; opening never reads it.
    @discardableResult
    func setState(_ newState: DrawerState, userInitiated: Bool = true, completion: ((Bool) -> Void)? = nil) -> Bool {
        // A refusal from an earlier (say, launch) attempt must never surface on a later click.
        if userInitiated { refusalNotice = nil }
        guard !isNoOp(current: state, requested: newState, userInitiated: userInitiated) else {
            completion?(true)
            return true
        }
        guard newState == .closed, allowlistMenuBar else {
            let changed = finishChange(to: newState, userInitiated: userInitiated, displays: nil)
            completion?(changed)
            return changed
        }
        // Closing needs the allowlist, and Accessibility to see what's in the drawer.
        guard DRMenuBarRestriction.isAvailable() else {
            Self.log.error("Refused to close: the menu bar allowlist isn't available")
            refusalNotice = Self.unavailableNotice
            completion?(false)
            return false
        }
        guard MenuBarLayout.isTrusted else {
            Self.log.notice("Refused to close: Drawer isn't allowed to use Accessibility")
            if userInitiated { MenuBarLayout.requestTrust() }
            refusalNotice = Self.accessibilityNotice
            completion?(false)
            return false
        }
        // One read at a time: a second click while one is running does nothing.
        guard !closeReadInFlight else { return true }
        closeReadInFlight = true
        let generation = changeGeneration
        let started = Date()

        func read() {
            Self.readGate.enqueueRead(on: Self.accessibilityQueue) {
                let displays = MenuBarLayout.displays()
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { handle(displays) }
                }
            }
        }
        func handle(_ displays: [MenuBarLayout.Display]) {
            Self.log.debug("menu bar read for a close took \(Date().timeIntervalSince(started), privacy: .public) s")
            // The drawer changed while the read ran (for example it was opened);
            // that newer change wins.
            guard generation == changeGeneration, state != newState else {
                closeReadInFlight = false
                completion?(true)
                return
            }
            let found = drawerDisplay(in: displays)
            let refusal = closeRefusal(
                handleMinX: found?.display.slot(for: handleItem)?.minX, wallMinX: found?.display.slot(for: wallItem)?.minX,
                handleClear: found?.handleClear ?? true, wallClear: found?.wallClear ?? true
            )
            if shouldRetryClose(
                refusal: refusal,
                sinceOpen: lastOpenedAt.map { Date().timeIntervalSince($0) },
                retriedFor: Date().timeIntervalSince(started)
            ) {
                Self.log.debug("couldn't find the brackets just after an open; looking again")
                DispatchQueue.main.asyncAfter(deadline: .now() + closeRetryInterval) { MainActor.assumeIsolated { read() } }
                return
            }
            closeReadInFlight = false
            completion?(finishChange(to: newState, userInitiated: userInitiated, displays: displays))
        }
        read()
        return true
    }

    /// The display to read the drawer from, and whether both brackets are in the menu bar
    /// itself (`trusted`), not stacked in the overflow menu beside a notch. When none
    /// qualifies it falls back to a display with the wall, untrusted.
    private func drawerDisplay(in displays: [MenuBarLayout.Display]) -> (display: MenuBarLayout.Display, trusted: Bool, handleClear: Bool, wallClear: Bool)? {
        func clear(_ display: MenuBarLayout.Display) -> (handle: Bool, wall: Bool)? {
            guard let handle = display.slot(for: handleItem), let wall = display.slot(for: wallItem) else { return nil }
            let others = display.slots.map(\.slot)
            return (isClear(handle, of: others.filter { $0 != handle }), isClear(wall, of: others.filter { $0 != wall }))
        }
        let candidates = displays.map { display -> (hasWall: Bool, bothClear: Bool) in
            let flags = clear(display)
            return (display.slot(for: wallItem) != nil, flags.map { $0.handle && $0.wall } ?? false)
        }
        guard let chosen = chooseDisplay(candidates) else { return nil }
        let display = displays[chosen.index]
        let flags = clear(display)
        return (display, chosen.trusted, flags?.handle ?? true, flags?.wall ?? true)
    }

    /// Applies a state change on the main thread. `displays` is the menu bar as read for a
    /// close on macOS 27.
    private func finishChange(to newState: DrawerState, userInitiated: Bool, displays: [MenuBarLayout.Display]?) -> Bool {
        var handleMinX = handleItem.button?.window?.frame.minX
        var wallMinX = wallItem.button?.window?.frame.minX
        var drawerDisplay: MenuBarLayout.Display?
        var handleClear = true
        var wallClear = true
        var trusted = false
        if let displays {
            let chosen = self.drawerDisplay(in: displays)
            drawerDisplay = chosen?.display
            trusted = chosen?.trusted ?? false
            handleClear = chosen?.handleClear ?? true
            wallClear = chosen?.wallClear ?? true
            handleMinX = drawerDisplay?.slot(for: handleItem)?.minX
            wallMinX = drawerDisplay?.slot(for: wallItem)?.minX
        }
        closeReadClocks = displays.map { ($0.compactMap(\.clock), $0.count) }
        if let displays {
            lastStackedCount = stackedSlotCount((drawerDisplay ?? displays.first)?.slots.map(\.slot) ?? [])
            updateLabels()
        }
        Self.log.debug("setState \(newState.rawValue, privacy: .public) handle=\(String(describing: handleMinX), privacy: .public) wall=\(String(describing: wallMinX), privacy: .public)")
        if newState == .closed, let refusal = closeRefusal(handleMinX: handleMinX, wallMinX: wallMinX, handleClear: handleClear, wallClear: wallClear) {
            switch refusal {
            case .misplaced:
                Self.log.notice("Refused to close: the handle is not left of the wall")
                refusalNotice = Self.misplacedHandleNotice
            case .crowded:
                Self.log.notice("Refused to close: a bracket is stacked under other icons (the menu bar is too full)")
                refusalNotice = crowdedNotice()
            case .notFound:
                Self.log.notice("Refused to close: couldn't find the handle or the wall in the menu bar")
                refusalNotice = Self.slotsNotFoundNotice
            }
            if userInitiated, shouldBeepOnRefusal(refusal) { NSSound.beep() }
            return false
        }
        if allowlistMenuBar, newState == .closed {
            hiddenApps = hiddenAppsOnClose(
                inDrawer: appsInDrawer(on: drawerDisplay),
                saved: UserDefaults.standard.stringArray(forKey: Self.hiddenAppsKey) ?? [],
                restoring: !userInitiated
            )
            let saved = UserDefaults.standard.stringArray(forKey: Self.hiddenAppsKey) ?? []
            if let toSave = hiddenAppsToSave(new: hiddenApps, saved: saved, trusted: trusted, restoring: !userInitiated) {
                UserDefaults.standard.set(toSave.sorted(), forKey: Self.hiddenAppsKey)
            }
        }
        closeIsTrusted = trusted
        changeGeneration += 1
        state = newState
        if newState == .open { lastOpenedAt = Date() }
        lastChangeWasUserInitiated = userInitiated
        apply(state)
        UserDefaults.standard.set(state.rawValue, forKey: Self.stateKey)
        if userInitiated && shouldAnimate(
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            userDisabled: UserDefaults.standard.bool(forKey: Self.animationsOffKey)
        ) {
            switch state {
            case .closed where allowlistMenuBar: bounce(wallItem, face: wallFace, image: closedImageValue, nativeSymbol: true)
            case .closed: bounce(frontItem, face: frontFace, image: closedImageValue, nativeSymbol: true)
            case .open: bounce(wallItem, face: wallFace, image: wallImage, nativeSymbol: false)
            }
        }
        return true
    }

    @objc private func itemClicked(_ sender: NSStatusBarButton) {
        let item = [handleItem, wallItem, frontItem].first { $0.button === sender } ?? wallItem
        let event = NSApp.currentEvent
        switch clickAction(eventType: event?.type, modifiers: event?.modifierFlags ?? []) {
        case .showMenu:
            showMenu(from: item)
        case .toggle:
            setState(state.toggled) { [weak self] changed in
                // A beep alone is easy to miss; say why, right where they clicked.
                if !changed, let self { self.showMenu(from: item, notice: self.refusalNotice) }
            }
        }
    }

    /// Same as a left-click, including explaining a refusal.
    @objc private func toggleFromMenu() {
        setState(state.toggled) { [weak self] changed in
            if !changed, let self { self.showMenu(from: self.wallItem, notice: self.refusalNotice) }
        }
    }

    private static let helpURL = URL(string: "https://github.com/tommcfarlin/drawer#setup")!

    /// Opens the page a refusal notice points to.
    @objc private func openNoticeHelp(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { NSWorkspace.shared.open(url) }
    }

    @objc private func showHelp() {
        NSWorkspace.shared.open(Self.helpURL)
    }

    private static let menuBarFullNotice = MenuNotice(String(localized: "The Menu Bar Is Too Full to Close the Drawer"))
    private static let misplacedHandleNotice = MenuNotice(String(localized: "Move [ to the Left of ] to Use the Drawer"))
    private static let slotsNotFoundNotice = MenuNotice(String(localized: "Can't Find the Drawer in the Menu Bar"))
    private static let accessibilityNotice = MenuNotice(String(localized: "Allow Drawer in Accessibility Settings to Close the Drawer"))
    private static let unavailableNotice = MenuNotice(String(localized: "This Version of macOS Can't Hide Menu Bar Icons"))

    /// Attach the menu only while it's open so a plain left-click keeps toggling.
    private func showMenu(from item: NSStatusItem, notice: MenuNotice? = nil) {
        item.menu = makeMenu(notice: notice)
        item.button?.performClick(nil)
        item.menu = nil
    }

    /// Built each time it opens so its contents can reflect the current state.
    /// A notice, if given, appears first as a dimmed, unclickable line; otherwise the
    /// notch hint does, when there is one.
    private func makeMenu(notice: MenuNotice?) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        // A refused or failed close takes priority over the notch hint.
        let lines = notice?.lines ?? currentHint()
        if !lines.isEmpty {
            for text in lines {
                let line = NSMenuItem(title: text, action: nil, keyEquivalent: "")
                line.isEnabled = false
                menu.addItem(line)
            }
            if let help = notice?.help {
                let item = NSMenuItem(title: help.title, action: #selector(openNoticeHelp(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = help.url
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }

        let toggle = NSMenuItem(title: state.menuActionTitle, action: #selector(toggleFromMenu), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        menu.addItem(.separator())

        let animations = NSMenuItem(title: String(localized: "Turn Off Animations"), action: #selector(toggleAnimations), keyEquivalent: "")
        animations.target = self
        animations.state = UserDefaults.standard.bool(forKey: Self.animationsOffKey) ? .on : .off
        animations.toolTip = String(localized: "Stops the icon from bouncing when the drawer opens or closes.")
        animations.setAccessibilityLabel(String(localized: "Turn off animations"))
        menu.addItem(animations)
        menu.addItem(.separator())

        let help = NSMenuItem(title: String(localized: "How to Use Drawer…"), action: #selector(showHelp), keyEquivalent: "")
        help.target = self
        menu.addItem(help)

        let about = NSMenuItem(title: String(localized: "About Drawer"), action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: String(localized: "Quit Drawer"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
        return menu
    }

    /// The dimmed hint lines when there is no notice: the notch hint on macOS 26, the
    /// crowded-menu-bar hint on macOS 27.
    private func currentHint() -> [String] {
        allowlistMenuBar
            ? crowdedHint(stackedCount: lastStackedCount, drawerIsOpen: state == .open)
            : notchHint(for: notchFitToExplainNow().fit, drawerIsOpen: state == .open)
    }

    private func apply(_ state: DrawerState) {
        if allowlistMenuBar {
            applyAllowlist(state)
            updateLabels()
            return
        }
        if state.showsFront {
            if !frontItem.isVisible {
                // A re-shown item lands wherever its saved position says, and the menu
                // bar doesn't save one on its own. Point it just right of the wall, and
                // show it before the wall stretches so it isn't pushed off-screen with it.
                positionFrontNextToWall()
                frontItem.isVisible = true
            }
            // Every close is checked, including a launch into the closed state: a
            // missing front means there's nothing to click to get the icons back.
            confirmFrontIsShowing()
        }
        wallItem.length = wallLength(for: state)
        if !state.showsFront { frontItem.isVisible = false }

        updateLabels()
        // Measure once the menu bar has laid out the change.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.notchRefreshDelay) { [weak self] in
            self?.refreshNotchTooltip()
        }
    }

    /// On macOS 27 the labels also identify Drawer's items in the menu bar's
    /// Accessibility tree, so they're set from the start.
    private func updateLabels() {
        for (part, item) in parts {
            // From macOS 27 the wall is the closed drawer.
            let shown = allowlistMenuBar && state == .closed && part == .wall ? .front : part
            item.button?.setAccessibilityLabel(accessibilityLabel(for: shown))
            item.button?.setAccessibilityHelp(accessibilityHelp(for: state))
            item.button?.toolTip = state.menuActionTitle
        }
        // From macOS 27 the wall is the drawer's visible edge, open or closed.
        if allowlistMenuBar, let first = crowdedHint(stackedCount: lastStackedCount, drawerIsOpen: state == .open).first {
            wallItem.button?.toolTip = state.menuActionTitle + "\n" + first
        }
    }

    /// Adds the notch hint's first line to the tooltip of the drawer's visible edge:
    /// `]` while open, the archive box while closed.
    private func refreshNotchTooltip(attempt: Int = 1) {
        let edge = state == .open ? wallItem : frontItem
        let (fit, measured) = notchFitToExplainNow()
        if let first = (allowlistMenuBar ? crowdedHint(stackedCount: lastStackedCount, drawerIsOpen: state == .open) : notchHint(for: fit, drawerIsOpen: state == .open)).first {
            edge.button?.toolTip = state.menuActionTitle + "\n" + first
        } else {
            edge.button?.toolTip = state.menuActionTitle
        }
        // Just after a change, the menu bar may not have placed Drawer's items yet.
        if !measured, attempt < Self.notchRefreshAttempts {
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.notchRefreshDelay) { [weak self] in
                self?.refreshNotchTooltip(attempt: attempt + 1)
            }
        }
    }

    private static func seedFrontPosition() {
        let defaults = UserDefaults.standard
        // The menu bar remembers the front as hidden when Drawer quits with the drawer
        // open, and re-creating a remembered-hidden item discards its saved position.
        // Drawer manages the front's visibility itself, so forget that flag.
        defaults.removeObject(forKey: frontVisibilityKey)
        guard let seeded = seededFrontPosition(savedWallPosition: defaults.object(forKey: wallPositionKey) as? Double) else { return }
        defaults.set(seeded, forKey: frontPositionKey)
    }

    private static func currentDisplaySignature() -> String {
        displaySignature(screens: NSScreen.screens.map { screen in
            let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            return (Int(screen.frame.width), Int(screen.frame.height), id.map { CGDisplayIsBuiltin($0) != 0 } ?? false)
        })
    }

    /// Like the front, the handle is remembered as hidden when Drawer quits with the drawer
    /// closed (macOS 27), and the menu bar then discards its position. Forget that flag
    /// and put the position back from Drawer's own copy for this display setup. The menu
    /// bar's key is global, so a saved setup overwrites it; an unknown setup is left alone.
    private static func seedHandlePosition() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: handleVisibilityKey)
        let signature = currentDisplaySignature()
        var map = defaults.dictionary(forKey: handleBackupsKey) as? [String: Double] ?? [:]
        if defaults.object(forKey: handleBackupKey) != nil {
            map = migratedHandleBackups(old: defaults.object(forKey: handleBackupKey) as? Double, signature: signature, map: map)
            defaults.set(map, forKey: handleBackupsKey)
            defaults.removeObject(forKey: handleBackupKey)
        }
        if case .set(let position) = handleSeed(signature: signature, map: map, current: defaults.object(forKey: handlePositionKey) as? Double) {
            defaults.set(position, forKey: handlePositionKey)
        }
    }

    /// Called just before the handle is hidden, while the menu bar still has its position.
    /// `trusted` is whether this close read a clear layout (see `chooseDisplay`).
    private func backUpHandlePosition(trusted: Bool) {
        let defaults = UserDefaults.standard
        var position = defaults.object(forKey: Self.handlePositionKey) as? Double
        var derivedFromFrame = false
        // The menu bar only saves a position after someone drags the item, so work it
        // out from where the handle is now (recording it doesn't move the handle).
        if position == nil, let window = handleItem.button?.window, let screen = window.screen {
            position = preferredPosition(itemMaxX: window.frame.maxX, screenMaxX: screen.frame.maxX)
            derivedFromFrame = true
            defaults.set(position, forKey: Self.handlePositionKey)
        }
        guard let position, shouldBackUp(trusted: trusted, derivedFromFrame: derivedFromFrame) else { return }
        var map = defaults.dictionary(forKey: Self.handleBackupsKey) as? [String: Double] ?? [:]
        map[Self.currentDisplaySignature()] = position
        defaults.set(map, forKey: Self.handleBackupsKey)
    }

    /// Positions only order correctly against other saved positions, so make sure the
    /// wall has one (recording where it already is doesn't move it), then place the
    /// front just below it.
    private func positionFrontNextToWall() {
        let defaults = UserDefaults.standard
        var wallPosition = defaults.object(forKey: Self.wallPositionKey) as? Double
        if wallPosition == nil, let wall = wallItem.button?.window, let screen = wall.screen {
            wallPosition = preferredPosition(itemMaxX: wall.frame.maxX, screenMaxX: screen.frame.maxX)
            defaults.set(wallPosition, forKey: Self.wallPositionKey)
        }
        guard let wallPosition else { return }
        let front = frontPreferredPosition(wallPosition: wallPosition)
        defaults.set(front, forKey: Self.frontPositionKey)
        Self.log.debug("wall position \(wallPosition, privacy: .public), front position \(front, privacy: .public)")
    }

    /// Safety net: if the front didn't land on screen, there'd be nothing to click to
    /// reopen the drawer, so reopen it.
    private func confirmFrontIsShowing() {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.frontCheckDelay) { [weak self] in
            guard let self, self.state == .closed else { return }
            let screens = NSScreen.screens.map(\.frame)
            let frame = self.frontItem.button?.window?.frame
            // Beside a notch, a hidden item keeps a frame inside the screen; ask the window list.
            let placed = frame.map { isPlaced($0, on: screens, isOnScreen: MenuBarWindows.isOnScreen(itemAt: $0)) } ?? false
            guard placed else {
                Self.log.error("The closed drawer didn't appear on screen (front frame \(frame.map { NSStringFromRect($0) } ?? "none", privacy: .public)); reopening")
                let explain = self.lastChangeWasUserInitiated
                self.setState(.open, userInitiated: false)
                if explain {
                    Self.log.notice("Explaining the reopen to the user")
                    self.showMenu(from: self.wallItem, notice: Self.menuBarFullNotice)
                }
                return
            }
        }
    }

    // MARK: - Allowlist (macOS 27)

    /// The bundle IDs of the apps whose icons sit between the brackets. System items
    /// (owned by `MenuBarAgent`) can't be left off the allowlist one by one, so they stay.
    private func appsInDrawer(on display: MenuBarLayout.Display?) -> [String] {
        guard let display, let handle = display.slot(for: handleItem), let wall = display.slot(for: wallItem) else { return [] }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let agentPIDs = Set(NSRunningApplication.runningApplications(withBundleIdentifier: MenuBarLayout.agentBundleID).map(\.processIdentifier))
        let slots = display.slots
            .filter { $0.owner != ownPID && !agentPIDs.contains($0.owner) }
            .map { (slot: $0.slot, owner: $0.owner) }
        let apps = owners(between: handle, and: wall, in: slots).compactMap {
            NSRunningApplication(processIdentifier: $0)?.bundleIdentifier
        }
        Self.log.debug("apps in the drawer: \(apps.joined(separator: ", "), privacy: .public)")
        return apps
    }

    private func applyAllowlist(_ state: DrawerState) {
        switch state {
        case .closed:
            lastRunningCount = NSWorkspace.shared.runningApplications.count
            refreshRestriction(causedByUserChange: true)
            backUpHandlePosition(trusted: closeIsTrusted)
            handleItem.isVisible = false
            startWatchingClock()
        case .open:
            cancelPendingAllowlistRefresh()
            stopWatchingClock()
            hiddenApps = []
            if shouldForgetHiddenApps(newState: .open, userInitiated: lastChangeWasUserInitiated) {
                UserDefaults.standard.removeObject(forKey: Self.hiddenAppsKey)
            }
            allowedNow = []
            if let restriction { DRMenuBarRestriction.invalidate(restriction) }
            restriction = nil
            handleItem.isVisible = true
        }
        if bouncingItem !== wallItem { wallItem.button?.image = restingImage(for: wallItem) }
    }

    /// Replaces the assertion with one allowing every running app but the drawer's.
    /// The newest assertion wins at once, so the old one is only dropped once the new one
    /// is active: the drawer's icons never flash back.
    /// `causedByUserChange` is true only for the refresh that a close itself starts; a
    /// refresh that happens later, in the background, never explains a failure with a menu.
    private func refreshRestriction(causedByUserChange: Bool = false) {
        let signpost = Perf.signposter.beginInterval("refreshRestriction")
        defer { Perf.signposter.endInterval("refreshRestriction", signpost) }
        // While Notification Center is passed through, the allowlist stays released;
        // it comes back when Notification Center closes.
        guard allowlistMenuBar, state == .closed, passThrough == .idle else { return }
        let running = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        let allowed = allowedAppsOnRefresh(previous: allowedNow, running: running, hidden: hiddenApps)
        allowedNow = Set(allowed)
        let previous = restriction
        let token = DRMenuBarRestriction.activateAllowing(allowed) { [weak self] error in
            guard let self else { return }
            if let error {
                Self.log.error("Couldn't hide the drawer's icons: \(error.localizedDescription, privacy: .public); reopening")
                // Don't leave the old assertion hiding icons while the drawer shows open.
                if let previous { DRMenuBarRestriction.invalidate(previous) }
                self.reopenAfterFailedClose(causedByUserChange: causedByUserChange)
                return
            }
            if let previous { DRMenuBarRestriction.invalidate(previous) }
        }
        guard let token else {
            Self.log.error("The menu bar allowlist is unavailable; reopening")
            if let previous { DRMenuBarRestriction.invalidate(previous) }
            restriction = nil
            reopenAfterFailedClose(causedByUserChange: causedByUserChange)
            return
        }
        restriction = token
    }

    /// The running apps changed. Quits are skipped by count (no array is built); a possible
    /// launch restarts a short timer, so a burst of launches refreshes once. The timer
    /// can't run past `allowlistRefreshMaxWait` from the first launch of the burst.
    private func runningAppsChanged() {
        guard allowlistMenuBar, state == .closed else { return }
        let count = NSWorkspace.shared.runningApplications.count
        defer { lastRunningCount = count }
        guard count >= lastRunningCount else { return }
        let now = Date()
        let first = burstFirstEvent ?? now
        burstFirstEvent = first
        burstLastEvent = now
        pendingAllowlistRefresh?.cancel()
        let wait = max(0, min(Self.allowlistRefreshDelay, Self.allowlistRefreshMaxWait - now.timeIntervalSince(first)))
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.firePendingAllowlistRefresh() }
        }
        pendingAllowlistRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    private func firePendingAllowlistRefresh() {
        guard let first = burstFirstEvent, let last = burstLastEvent else { return }
        let now = Date()
        let decision = debounceDecision(
            sinceFirstEvent: now.timeIntervalSince(first), sinceLastEvent: now.timeIntervalSince(last),
            delay: Self.allowlistRefreshDelay, maxWait: Self.allowlistRefreshMaxWait
        )
        guard decision == .fire else {
            let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.firePendingAllowlistRefresh() } }
            pendingAllowlistRefresh = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
            return
        }
        cancelPendingAllowlistRefresh()
        refreshRestrictionIfNeeded()
    }

    private func cancelPendingAllowlistRefresh() {
        pendingAllowlistRefresh?.cancel()
        pendingAllowlistRefresh = nil
        burstFirstEvent = nil
        burstLastEvent = nil
    }

    /// Helpers and services come and go all the time; only an app that isn't allowed yet
    /// needs a new assertion.
    private func refreshRestrictionIfNeeded() {
        guard allowlistMenuBar, state == .closed else { return }
        let running = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        guard allowlistNeedsRefresh(allowed: allowedNow, running: running, hidden: hiddenApps) else { return }
        Self.log.debug("an app launched while closed; refreshing the allowlist")
        refreshRestriction()
    }

    // MARK: - Notification Center

    // Any menu bar allowlist assertion blocks Notification Center, so while the drawer is
    // closed, clicking the clock does nothing. Drawer watches for that click, releases the
    // allowlist (the drawer's icons show for a moment), presses the clock itself (the
    // original click is already lost), and hides the icons again once Notification
    // Center closes. Only clock clicks pass through; the trackpad swipe doesn't.

    private func startWatchingClock() {
        guard allowlistMenuBar, clockMonitor == nil else { return }
        // The close read already walked the menu bar; look again only if it missed a clock.
        let read = closeReadClocks
        closeReadClocks = nil
        if let read, !shouldWalkForClocks(cached: read.clocks.count, displays: read.displays, displaysChanged: false) {
            clocks = read.clocks
            Self.log.debug("found \(read.clocks.count, privacy: .public) clock(s) in the close read")
        } else {
            refreshClocks()
        }
        clockMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseDown(at: NSEvent.mouseLocation) }
        }
    }

    private func stopWatchingClock() {
        if let clockMonitor { NSEvent.removeMonitor(clockMonitor) }
        clockMonitor = nil
        passThroughTimer?.invalidate()
        passThroughTimer = nil
        passThroughClock = nil
        passThroughPressedAt = nil
        pendingPress?.cancel()
        pendingPress = nil
        passThrough = .idle
    }

    /// Finding the clock takes up to a few seconds, too slow to do on the click, so it's
    /// found ahead of time: on close, and when displays change.
    private func refreshClocks() {
        guard allowlistMenuBar, state == .closed else { return }
        let (shouldAbandon, _) = Self.readGate.beginClockRefresh()
        let log = Self.log
        Self.accessibilityQueue.async(qos: .utility, flags: .enforceQoS) {
            let found = MenuBarLayout.clocks(shouldContinue: { !shouldAbandon() })
            // A close or restore read stepped in, or a newer lookup replaced this one:
            // drop the result. The close starts its own lookup (or reads the clocks itself).
            guard !shouldAbandon() else {
                log.debug("clock lookup stepped aside for a newer read")
                return
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.clocks = found
                    Self.log.debug("found \(found.count, privacy: .public) clock(s)")
                }
            }
        }
    }

    private func mouseDown(at location: CGPoint) {
        let point = topLeftPoint(fromAppKit: location, mainDisplayMaxY: NSScreen.screens.first?.frame.maxY ?? 0)
        let clock = clocks.first { isClockClick(at: point, clockFrames: [$0.frame]) }
        // With the menu bar hidden (auto-hide, full screen), a click there is on app content.
        if let clock, !menuBarCovers(clock.frame, menuBarFrames: MenuBarWindows.menuBarFrames()) { return }
        guard shouldPassThrough(state: state, usesAllowlist: allowlistMenuBar, phase: passThrough, clickIsOnClock: clock != nil),
              let clock else { return }
        Self.log.notice("Clock clicked while closed; opening Notification Center")
        passThrough = .waiting(elapsed: 0)
        if let restriction { DRMenuBarRestriction.invalidate(restriction) }
        restriction = nil
        allowedNow = []
        passThroughClock = clock
        passThroughRetried = false
        passThroughPressedAt = nil
        // A press right after the release is ignored; give the block time to lift.
        pressClock(clock, after: passThroughPressDelay, isFirstPress: true)
        passThroughTimer?.invalidate()
        let timer = Timer(timeInterval: Self.passThroughInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.watchNotificationCenter() }
        }
        // The poll doesn't need to be exact; let the system coalesce its wake-ups.
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        passThroughTimer = timer
    }

    /// Presses the clock through Accessibility on a background queue. If the cached
    /// element went stale (the menu bar restarted), it looks for the clock once more.
    private func pressClock(_ clock: MenuBarLayout.Clock, after delay: TimeInterval = 0, isFirstPress: Bool = false) {
        let log = Self.log
        pendingPress?.cancel()
        // Presses have their own queue so a slow clock lookup can't hold one back.
        let work = DispatchWorkItem { [weak self] in
            if isFirstPress {
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.passThroughPressedAt = Date() } }
            }
            var result = AXUIElementPerformAction(clock.element, kAXPressAction as CFString)
            if result != .success {
                let fresh = MenuBarLayout.clocks().first { $0.frame.intersects(clock.frame) }
                result = fresh.map { AXUIElementPerformAction($0.element, kAXPressAction as CFString) } ?? result
            }
            if result != .success {
                log.error("Couldn't open Notification Center (\(result.rawValue, privacy: .public))")
            }
        }
        pendingPress = work
        Self.pressQueue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func watchNotificationCenter() {
        let sincePress = passThroughPressedAt.map { Date().timeIntervalSince($0) }
        if shouldRetryPress(passThrough, sincePress: sincePress, alreadyRetried: passThroughRetried), let clock = passThroughClock {
            Self.log.notice("Notification Center hasn't appeared; pressing the clock again")
            passThroughRetried = true
            pressClock(clock)
        }
        switch passThroughStep(passThrough, notificationCenterOpen: MenuBarLayout.notificationCenterIsOpen, interval: Self.passThroughInterval) {
        case let .keepWatching(phase):
            passThrough = phase
        case .restore:
            Self.log.notice("Notification Center closed; hiding the drawer's icons again")
            passThroughTimer?.invalidate()
            passThroughTimer = nil
            passThroughClock = nil
            passThroughPressedAt = nil
            pendingPress?.cancel()
            pendingPress = nil
            passThrough = .idle
            refreshRestriction()
        }
    }

    private func reopenAfterFailedClose(causedByUserChange: Bool) {
        guard state == .closed else { return }
        let explain = shouldExplainReopen(lastChangeWasUserInitiated: lastChangeWasUserInitiated, causedByUserChange: causedByUserChange)
        setState(.open, userInitiated: false)
        if explain {
            Self.log.notice("Explaining the reopen to the user")
            showMenu(from: wallItem, notice: Self.unavailableNotice)
        }
    }

    /// What an item shows when it isn't bouncing. From macOS 27 the wall is the archive
    /// box while closed.
    private func restingImage(for item: NSStatusItem) -> NSImage? {
        if item === wallItem {
            return allowlistMenuBar && state == .closed ? closedImageValue : wallImage
        }
        return item === frontItem ? closedImageValue : item.button?.image
    }

    // MARK: - Notch

    /// How the notch affects the drawer right now, worst case across notched displays,
    /// and whether any display has a notch at all. `fit` is nil when Drawer's own items
    /// haven't been laid out yet (for example, just after opening), so it can't tell.
    func currentNotchFit() -> (hasNotch: Bool, fit: NotchFit?) {
        // From macOS 27, status items aren't in the window list, so there's nothing to
        // measure; the system's overflow menu now holds whatever doesn't fit.
        guard !allowlistMenuBar else { return (false, nil) }
        // Drawer's own frames may come from any display's menu bar copy; carry each one
        // over to the notched display by its distance from the right edge.
        func offset(of item: NSStatusItem) -> CGFloat? {
            guard let window = item.button?.window, let screen = window.screen, item.isVisible else { return nil }
            return offsetFromRightEdge(itemMinX: window.frame.minX, screenMaxX: screen.frame.maxX)
        }
        let handleOffset = state == .open ? offset(of: handleItem) : nil
        let edgeOffset = state == .open ? offset(of: wallItem) : offset(of: frontItem)

        let displays = MenuBarWindows.notchedDisplays()
        let measurable = state == .open ? (handleOffset != nil && edgeOffset != nil) : edgeOffset != nil
        guard measurable else { return (!displays.isEmpty, nil) }
        let fits = displays.map { display in
            notchFit(
                items: display.windows,
                handleMinX: handleOffset.map { minX(atOffsetFromRightEdge: $0, screenMaxX: display.screenMaxX) },
                wallMinX: edgeOffset.map { minX(atOffsetFromRightEdge: $0, screenMaxX: display.screenMaxX) }
            )
        }
        let result = worst(fits)
        Self.log.debug("notch fit: \(String(describing: result), privacy: .public) across \(fits.count, privacy: .public) notched display(s)")
        return (!displays.isEmpty, result)
    }

    /// What the menu and tooltip should explain: measures now, remembers the result
    /// while open (so a closed drawer can still describe the open one), and forgets it
    /// when there's no notch or the displays have changed.
    private func notchFitToExplainNow() -> (fit: NotchFit, measured: Bool) {
        let (hasNotch, current) = currentNotchFit()
        let defaults = UserDefaults.standard
        let displays = MenuBarWindows.notchedDisplaySignature()

        if !hasNotch || defaults.string(forKey: Self.lastOpenDisplaysKey) != displays {
            if defaults.object(forKey: Self.lastOpenVisibleKey) != nil { defaults.removeObject(forKey: Self.lastOpenVisibleKey) }
            if defaults.object(forKey: Self.lastOpenDisplaysKey) != nil { defaults.removeObject(forKey: Self.lastOpenDisplaysKey) }
        }
        if hasNotch, state == .open, let current, current != .outsideDoesNotFit {
            let newVisible: Int?
            if case let .drawerPartlyHidden(visible) = current { newVisible = visible } else { newVisible = nil }
            // Write only on a change: this runs every time the menu or tooltip is built.
            if shouldWriteNotchDefaults(
                storedVisible: defaults.object(forKey: Self.lastOpenVisibleKey) as? Int,
                storedDisplays: defaults.string(forKey: Self.lastOpenDisplaysKey),
                newVisible: newVisible,
                newDisplays: displays
            ) {
                if let newVisible {
                    defaults.set(newVisible, forKey: Self.lastOpenVisibleKey)
                } else {
                    defaults.removeObject(forKey: Self.lastOpenVisibleKey)
                }
                defaults.set(displays, forKey: Self.lastOpenDisplaysKey)
            }
        }

        let lastOpen = (defaults.object(forKey: Self.lastOpenVisibleKey) as? Int).map { NotchFit.drawerPartlyHidden(visible: $0) }
        let fit = notchFitToExplain(hasNotch: hasNotch, state: state, current: current, lastOpen: lastOpen)
        return (fit, !hasNotch || current != nil)
    }

    // MARK: - Bounce

    /// A quick bounce on the drawer's own icon: the archive box as it shuts, `]` as it
    /// opens. Other apps' icons can't be animated, so the motion stays on Drawer's.
    /// The button's image is swapped for a clear placeholder and an overlay for the
    /// length of the bounce, then restored, so the resting state is exactly as before.
    private func bounce(_ item: NSStatusItem, face: NSImageView, image: NSImage?, nativeSymbol: Bool) {
        // Wait a turn so a just-shown item has been laid out.
        DispatchQueue.main.async { [weak self] in
            guard let self, let button = item.button, let image else { return }
            self.bouncingItem = item
            face.image = image
            face.frame = CGRect(
                x: ((button.bounds.width - image.size.width) / 2).rounded(),
                y: ((button.bounds.height - image.size.height) / 2).rounded(),
                width: image.size.width,
                height: image.size.height
            )
            // A clear image of the same size keeps the item's width; with no image the
            // menu bar would shrink it and shift its neighbors for the bounce.
            button.image = NSImage(size: image.size)
            let placeholder = button.image
            face.isHidden = false

            if nativeSymbol {
                face.addSymbolEffect(.bounce, options: .nonRepeating)
            } else if let layer = face.layer {
                layer.add(Self.bounceAnimation(for: face.bounds), forKey: "bounce")
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + bounceDuration + 0.1) { [weak self] in
                face.isHidden = true
                face.removeAllSymbolEffects()
                face.layer?.removeAnimation(forKey: "bounce")
                // Only restore if nothing changed the item since.
                guard let self else { return }
                if self.bouncingItem === item { self.bouncingItem = nil }
                if button.image === placeholder { button.image = self.restingImage(for: item) }
            }
        }
    }

    /// Scales around the view's center (a layer-backed view's anchor is its corner).
    private static func bounceAnimation(for bounds: CGRect) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: "transform")
        animation.values = bounceScales.map { scale in
            var t = CATransform3DMakeTranslation(bounds.midX, bounds.midY, 0)
            t = CATransform3DScale(t, scale, scale, 1)
            t = CATransform3DTranslate(t, -bounds.midX, -bounds.midY, 0)
            return NSValue(caTransform3D: t)
        }
        animation.keyTimes = bounceKeyTimes.map { NSNumber(value: $0) }
        animation.duration = bounceDuration
        animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: bounceScales.count - 1)
        return animation
    }

    // MARK: - Images

    /// `[` or `]`, matching SF Symbols' regular weight at menu bar size. The drawing
    /// handler runs once per backing scale, so each display gets pixel-aligned strokes.
    private static func bracket(opening: Bool) -> NSImage {
        let image = NSImage(size: bracketSize, flipped: false) { _ in
            let ctm = NSGraphicsContext.current?.cgContext.ctm
            let scale = ctm.map { max(abs($0.a), abs($0.b)) } ?? 2
            NSColor.black.setFill()
            bracketRects(opening: opening, scale: scale).forEach { $0.fill() }
            return true
        }
        image.isTemplate = true
        return image
    }

    private static var closedImage: NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        guard let symbol = NSImage(systemSymbolName: closedSymbolName, accessibilityDescription: String(localized: "Closed drawer"))?
            .withSymbolConfiguration(config) else { return nil }
        // Set on a menu bar button as is, the symbol is clipped to a gate shape (the
        // bottom of the box is cut off). Redrawing it into a plain image of the same
        // size shows the whole box. Still a template image, so it follows the menu bar.
        let image = NSImage(size: symbol.size, flipped: false) { rect in
            symbol.draw(in: rect)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = String(localized: "Closed drawer")
        return image
    }

    @objc private func toggleAnimations() {
        let defaults = UserDefaults.standard
        defaults.set(!defaults.bool(forKey: Self.animationsOffKey), forKey: Self.animationsOffKey)
    }

    @objc private func showAbout() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: String(localized: "Drawer", comment: "App name"),
            .applicationIcon: NSApp.applicationIconImage as Any,
            .credits: Self.aboutCredits,
        ])
    }

    private static var aboutCredits: NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = .center

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style,
        ]

        func link(_ title: String, _ url: String) -> NSAttributedString {
            var linkAttributes = attributes
            linkAttributes[.link] = URL(string: url)!
            return NSAttributedString(string: title, attributes: linkAttributes)
        }

        let credits = NSMutableAttributedString()
        credits.append(NSAttributedString(
            string: String(localized: "Throw your menu bar icons into a drawer. Pull them out when you need them.") + "\n\n",
            attributes: attributes
        ))
        credits.append(link(String(localized: "Pressware", comment: "Company name"), "https://pressware.co?ref=drawer"))
        credits.append(NSAttributedString(string: " · ", attributes: attributes))
        credits.append(link(String(localized: "Contact"), "mailto:support@pressware.co"))
        return credits
    }
}
