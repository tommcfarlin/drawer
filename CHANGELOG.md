# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.5.0] - 2026-12-31

### Added
- When the drawer can't close because the menu bar is full, the right-click menu now says so in two short lines.
- The right-click menu has a "Why Can't I Close the Drawer…" item that opens a help page.

### Changed
- Drawer starts faster, does less work in the background, and takes up less disk space.
- The bracket and archive box icons in the menu bar are bolder and sit closer together.
- Drawer reads the menu bar with fewer requests to macOS, so restoring the drawer at launch should be faster on macOS 27.
- On macOS 27, closing the drawer does less work in the background, and clicking the clock still opens Notification Center as before.
- When many menu bar apps start at once while the drawer is closed on macOS 27, Drawer waits a moment and updates its list of hidden apps once, so a newly started app's icon may take a moment longer to appear.
- On macOS 27, closing the drawer while Drawer is still looking up the clock in the background now goes ahead right away instead of waiting for that lookup to finish.

### Fixed
- On macOS 27, when the menu bar is so full that icons pile up under the notch, Drawer's menu and tooltip now say some icons are stacked and suggest quitting apps or dragging a few into the drawer when you try to close it.
- If Drawer opens itself at launch because it could not restore a closed drawer, it keeps the apps you had hidden so they stay hidden next time, and a close attempted while the menu bar is too crowded no longer replaces your saved list.
- If your menu bar is too full and one of Drawer's brackets is hidden under other icons, such as beside the notch, closing the drawer now stops and asks you to make room, instead of silently hiding almost nothing.
- Drawer now remembers where the left bracket goes for each display setup, so moving between a laptop screen and an external monitor no longer puts it in the wrong place.
- If a notification banner is still on screen after you close Notification Center, the drawer's icons hide again instead of staying visible.
- On macOS 27, Notification Center stays open when you open it from the closed drawer, instead of closing right after it opens.
- The archive box shows in full when the drawer is closed, instead of being cut off.
- If the archive box ends up behind the notch, Drawer reopens the drawer so your icons stay reachable.
- A change you make to your menu bar is no longer undone when Drawer restores the drawer at launch.
- On macOS 27, the left bracket stays in its place after Drawer restarts.
- On macOS 27, apps that start after Drawer restarts stay hidden while the drawer is closed.

## [0.3.3] - 2026-11-23

### Fixed
- Clicking the drawer to close it works again on macOS 27.2, and if Drawer can't find its brackets, it now says so instead of blaming their order.

## [0.3.2] - 2026-11-06

### Fixed
- On macOS 27, clicking the clock while the drawer is closed now opens Notification Center, and the drawer's icons show until it closes.

## [0.3.1] - 2026-10-19

### Fixed
- On macOS 27, menu bar apps you open while the drawer is closed now show their icons right away, instead of staying hidden until the drawer opens.

## [0.3.0] - 2026-10-09

### Added
- Drawer works on macOS 27.
- On macOS 27, closing the drawer hides the apps inside it instantly, with no sliding, and the `]` turns into the archive box right where it was.
- On macOS 27, Drawer asks once for Accessibility access the first time you close the drawer, and explains in its menu if access isn't allowed yet.
- Drawer only uses Accessibility access to see which icons are between `[` and `]`.
- On macOS 27, apps you open while the drawer is closed still show their icons.

### Changed
- On macOS 27, the drawer hides whole apps, so an app with one icon inside the drawer and one outside hides both.
- On macOS 27, icons to the left of `[` stay visible when the drawer closes.
- On macOS 27, macOS's own icons such as Bluetooth and the clock stay visible even inside the drawer, while AirDrop, Focus, and Now Playing are hidden until the drawer opens.
- On macOS 27, the notch hint is turned off, because macOS 27 now has its own overflow menu for icons that don't fit.
- Drawer is no longer sandboxed, which Accessibility access requires; your bracket positions and settings carry over automatically.
- On macOS 27, Drawer needs to run from the Applications folder for the archive box to show while closed.

### Fixed
- Fixed the drawer flashing the archive box and reopening right away on macOS 27.

## [0.2.0] - 2026-09-23

### Added
- On a MacBook with a notch, Drawer tells you how many of the drawer's icons fit beside the notch, and suggests keeping your favorites right next to `]` so they stay visible.
- Drawer's right-click menu and tooltip show how many drawer icons fit, whether the drawer is open or closed.
- When the icons outside the drawer won't all fit beside the notch, Drawer warns you and suggests moving some into the drawer.
- It needs no special permissions, never pops up on its own, and changes nothing on Macs without a notched display.

### Fixed
- Fixed an issue where the drawer would reopen when starting Drawer again after quitting with the drawer open, so it now stays closed with its archive box in place.

## [0.1.1] - 2026-09-23

### Fixed
- Fixed a bug that could hide the archive box icon when launching Drawer with the drawer closed, trapping your menu bar icons.
- Drawer now automatically reopens if the archive icon goes missing, keeping your icons accessible.

## [0.1.0] - 2026-09-23

### Added
- A drawer in your menu bar, marked by `[` and `]`, that tidies away the menu bar icons you put inside it.
- Hold Command and drag icons to add them to or remove them from the drawer.
- Click the bracket icons to open or close the drawer and show or hide its contents.
- An archive icon appears when the drawer is closed; click it to open the drawer again.
- System icons like Wi-Fi, battery, and the clock always stay visible on the right side of the menu bar.
- The drawer's own icon gently bounces when you open or close it (the archive box on close, the `]` on open), unless Reduce Motion is enabled.
- Your drawer remembers whether it was open or closed the next time you open Drawer.
- Right-click the drawer for a menu with options to open or close it, learn how to use it, view app details, and quit.
- If the drawer can't close properly, Drawer alerts you with a sound and explains how to fix it; if the menu bar is too full to show the closed drawer, Drawer reopens it and tells you why.
- If macOS ever hides the archive icon, opening Drawer again (from Finder, Spotlight, or Launchpad) opens the drawer.
- Hovering over the drawer shows a tooltip saying what a click will do.
- Works with VoiceOver and keyboard navigation for accessibility.
- Menu bar icons are crisp on all displays and adapt to light and dark menu bars.
- Requires no special permissions, collects no data, and doesn't need an internet connection.
- All text is ready for translation into other languages.
- Requires macOS 26 Tahoe or later.
