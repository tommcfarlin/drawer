# Performance baseline

Numbers to compare each performance change against (#58 to #64). Each of those issues reports before and after against this table.

## Status: NOT YET MEASURED

The numbers need the installed Developer ID build running from `/Applications`, which opens and closes the drawer. They were not taken when this file was written. Fill the table in on screen, when Tom is away from the Mac.

## What is measured

| Metric | How | Median | Min | Max |
| --- | --- | --- | --- | --- |
| Launch to first item (s) | `launchToFirstItem` signpost, `scripts/perf-baseline.sh` | NOT YET MEASURED | | |
| Resident memory (MB) | `footprint -p Drawer`, 5 s after launch | NOT YET MEASURED | | |
| Idle CPU over 60 s (%) | `top -l 2 -s 60 -pid <pid>` | NOT YET MEASURED | | |
| Close read time (s) | debug line `menu bar read for a close took ... s` (the `displays()` read) | NOT YET MEASURED | | |
| `clocks()` (s) | `clocks` signpost | NOT YET MEASURED | | |
| `refreshRestriction()` (s) | `refreshRestriction` signpost | NOT YET MEASURED | | |

Record at least 5 runs of each; report median, min and max.

Machine: NOT YET MEASURED (date, macOS version and build, hardware model, display setup, Drawer version and build).

## Signposts

`OSSignposter`, subsystem `co.pressware.drawer`, category `perf` (`Drawer/Signposts.swift`). Intervals: `displays` and `clocks` (`MenuBarLayout`), `refreshRestriction` (`StatusBarController`), `launchToFirstItem` (`AppDelegate`: from the start of launch until the three items exist). With nobody recording they cost almost nothing.

Live:

```
log stream --level debug --signpost --predicate 'subsystem == "co.pressware.drawer" AND category == "perf"'
```

Recorded, with Instruments from the command line:

```
xcrun xctrace record --template 'os_signpost' --attach Drawer --time-limit 60s --output drawer.trace
```

## Procedure (on screen, Tom away)

1. Install the Developer ID build in `/Applications` (Drawer's own items only draw under the allowlist from there). Note its version and build.
2. Quit other busy apps. Note the display setup.
3. Run `scripts/perf-baseline.sh 5` from a terminal with Accessibility access. It relaunches Drawer 5 times and records launch time, memory and idle CPU.
4. Close and open the drawer 5 times, then read the close read times from the log (the script prints the command).
5. Repeat steps 3 and 4 once more. The second set must fall inside the first set's min to max range; if not, the environment is too noisy, so quiet it and rerun.
6. Leave the drawer as it was, and fill in the table above.

To confirm the signposts cost nothing, compare the close read median with nobody recording to the baseline range.

## Menu bar dump

`scripts/dump-menubar.swift` prints each display's slots (minX, width, owner pid, bundle ID, role) from `MenuBarAgent`'s Accessibility tree. Read-only; needs Accessibility access for the terminal. Two runs on an unchanged menu bar are identical, so a `diff` of before and after shows exactly what a change moved:

```
swift scripts/dump-menubar.swift > before.txt
swift scripts/dump-menubar.swift > after.txt
diff before.txt after.txt
```
