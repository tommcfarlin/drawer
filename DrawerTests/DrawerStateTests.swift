import XCTest

final class DrawerStateTests: XCTestCase {

    // MARK: - toggled

    func testToggledFromOpenIsClosed() {
        XCTAssertEqual(DrawerState.open.toggled, .closed)
    }

    func testToggledFromClosedIsOpen() {
        XCTAssertEqual(DrawerState.closed.toggled, .open)
    }

    // MARK: - front

    func testFrontHiddenWhileOpen() {
        XCTAssertFalse(DrawerState.open.showsFront)
    }

    func testFrontShownWhileClosed() {
        XCTAssertTrue(DrawerState.closed.showsFront)
    }

    func testClosedSymbolIsArchiveBox() {
        XCTAssertEqual(closedSymbolName, "archivebox")
    }

    // MARK: - menuActionTitle

    func testOpenMenuActionClosesDrawer() {
        XCTAssertEqual(DrawerState.open.menuActionTitle, "Close Drawer")
    }

    func testClosedMenuActionOpensDrawer() {
        XCTAssertEqual(DrawerState.closed.menuActionTitle, "Open Drawer")
    }

    // MARK: - accessibility

    func testEachPartHasADistinctLabel() {
        let labels = DrawerPart.allCases.map(accessibilityLabel(for:))
        XCTAssertEqual(Set(labels).count, DrawerPart.allCases.count)
    }

    func testPartLabels() {
        XCTAssertEqual(accessibilityLabel(for: .handle), "Drawer, left edge")
        XCTAssertEqual(accessibilityLabel(for: .wall), "Drawer, right edge")
        XCTAssertEqual(accessibilityLabel(for: .front), "Closed drawer")
    }

    func testOpenHelpDescribesClosing() {
        XCTAssertEqual(accessibilityHelp(for: .open), "Click to close the drawer.")
    }

    func testClosedHelpDescribesOpening() {
        XCTAssertEqual(accessibilityHelp(for: .closed), "Click to open the drawer.")
    }

    // MARK: - wallLength

    func testClosedWallLength() {
        XCTAssertEqual(wallLength(for: .closed), 10_000)
    }

    func testOpenWallLengthIsVariable() {
        XCTAssertEqual(wallLength(for: .open), NSStatusItem.variableLength)
    }

    // MARK: - preferred positions

    func testPreferredPositionMatchesWhatTheMenuBarSaves() {
        // Observed: a wall spanning x 2104–2127 on a 2560pt screen is saved as 433.
        XCTAssertEqual(preferredPosition(itemMaxX: 2127, screenMaxX: 2560), 433)
    }

    func testPreferredPositionOnSecondaryScreen() {
        XCTAssertEqual(preferredPosition(itemMaxX: -200, screenMaxX: 0), 200)
    }

    func testFrontSortsJustRightOfWall() {
        XCTAssertEqual(frontPreferredPosition(wallPosition: 433), 432)
    }

    // MARK: - closeRefusal and slotIndicesToKeep

    func testCloseRefusalNotFoundWhenASlotIsMissing() {
        XCTAssertEqual(closeRefusal(handleMinX: nil, wallMinX: 200), .notFound)
        XCTAssertEqual(closeRefusal(handleMinX: 100, wallMinX: nil), .notFound)
    }

    func testCloseRefusalMisplacedWhenHandleIsRightOfWall() {
        XCTAssertEqual(closeRefusal(handleMinX: 300, wallMinX: 200), .misplaced)
    }

    func testCloseRefusalNilWhenOrdered() {
        XCTAssertNil(closeRefusal(handleMinX: 100, wallMinX: 200))
    }

    func testCloseRefusalCrowdedWhenAHandleOrWallIsStacked() {
        XCTAssertNil(closeRefusal(handleMinX: 100, wallMinX: 200, handleClear: true, wallClear: true))
        XCTAssertEqual(closeRefusal(handleMinX: 100, wallMinX: 200, handleClear: false, wallClear: true), .crowded)
        XCTAssertEqual(closeRefusal(handleMinX: 100, wallMinX: 200, handleClear: true, wallClear: false), .crowded)
    }

    func testCloseRefusalCrowdedOutranksMisplacedButNotNotFound() {
        XCTAssertEqual(closeRefusal(handleMinX: 200, wallMinX: 100, handleClear: true, wallClear: true), .misplaced)
        XCTAssertEqual(closeRefusal(handleMinX: 200, wallMinX: 100, handleClear: false, wallClear: true), .crowded)
        XCTAssertEqual(closeRefusal(handleMinX: nil, wallMinX: 200, handleClear: false, wallClear: false), .notFound)
    }

    func testCloseRefusalDefaultsToClear() {
        XCTAssertNil(closeRefusal(handleMinX: 100, wallMinX: 200))
    }

    func testCrowdedCloseIsNeverRetried() {
        XCTAssertFalse(shouldRetryClose(refusal: .crowded, sinceOpen: 0.5, retriedFor: 0))
    }

    func testChooseDisplayPrefersClearThenWallThenNil() {
        XCTAssertEqual(chooseDisplay([(true, false), (true, true)])?.index, 1)
        XCTAssertEqual(chooseDisplay([(true, false), (true, true)])?.trusted, true)
        XCTAssertEqual(chooseDisplay([(true, false)])?.index, 0)
        XCTAssertEqual(chooseDisplay([(true, false)])?.trusted, false)
        XCTAssertNil(chooseDisplay([(false, false)]))
        XCTAssertNil(chooseDisplay([]))
    }

    func testStackedHandleFromTheNotchedMenuBarIsNotClear() {
        // Claude, Finicky, CleanShot X, Google Drive, Tinycast and `[` stacked behind the notch.
        let stacked = [1182, 1184, 1188, 1190, 1196].map { MenuBarSlot(minX: CGFloat($0), width: 22) }
        let handle = MenuBarSlot(minX: 1198, width: 18)
        XCTAssertFalse(isClear(handle, of: stacked))
        XCTAssertTrue(isClear(MenuBarSlot(minX: 1304, width: 22), of: stacked + [handle]))
    }

    func testSlotsWithRolesAreKept() {
        // macOS 27.2: one group per slot, all with a role.
        let frames = [CGRect(x: 0, y: 0, width: 25, height: 30), CGRect(x: 30, y: 0, width: 23, height: 30)]
        XCTAssertEqual(slotIndicesToKeep(frames: frames, hasNoRole: [false, false]), [0, 1])
    }

    func testDuplicateFramesKeepThePlainElement() {
        // macOS 27.0: a group, then a plain element with the same frame.
        let f = CGRect(x: 0, y: 0, width: 25, height: 30)
        XCTAssertEqual(slotIndicesToKeep(frames: [f, f], hasNoRole: [false, true]), [1])
        XCTAssertEqual(slotIndicesToKeep(frames: [f, f], hasNoRole: [true, false]), [0])
    }

    func testDuplicateFramesWithoutAPlainElementKeepTheFirst() {
        let f = CGRect(x: 0, y: 0, width: 25, height: 30)
        XCTAssertEqual(slotIndicesToKeep(frames: [f, f], hasNoRole: [false, false]), [0])
    }

    // MARK: - hiddenAppsOnClose

    func testUserCloseHidesOnlyWhatIsInTheDrawerNow() {
        XCTAssertEqual(hiddenAppsOnClose(inDrawer: ["a", "b"], saved: ["c"], restoring: false), ["a", "b"])
    }

    func testRestoreKeepsAppsThatHaveNotStartedYet() {
        // c was hidden last time but is a login item that has not started.
        XCTAssertEqual(hiddenAppsOnClose(inDrawer: ["a"], saved: ["a", "c"], restoring: true), ["a", "c"])
    }

    func testRestoreWithNothingSavedUsesTheDrawer() {
        XCTAssertEqual(hiddenAppsOnClose(inDrawer: ["a"], saved: [], restoring: true), ["a"])
    }

    func testAnAppNeverHiddenIsStillAllowed() {
        // A newly installed app is not in the saved set, so it still shows (0.3.1).
        let hidden = hiddenAppsOnClose(inDrawer: ["a"], saved: ["a"], restoring: true)
        XCTAssertEqual(allowedApps(running: ["a", "new"], hidden: hidden), ["new"])
    }

    // MARK: - hiddenAppsToSave, shouldForgetHiddenApps

    func testAnUntrustedCloseNeverWritesTheList() {
        XCTAssertNil(hiddenAppsToSave(new: ["a"], saved: ["a", "b", "c"], trusted: false, restoring: false))
    }

    func testATrustedCloseReplacesTheListEvenWhenSmaller() {
        XCTAssertEqual(hiddenAppsToSave(new: ["a"], saved: ["a", "b", "c"], trusted: true, restoring: false), ["a"])
    }

    func testATrustedCloseMayEmptyTheList() {
        XCTAssertEqual(hiddenAppsToSave(new: [], saved: ["a", "b"], trusted: true, restoring: false), [])
    }

    func testARestoringCloseNeverWritesAnEmptyListOverASavedOne() {
        XCTAssertNil(hiddenAppsToSave(new: [], saved: ["a", "b"], trusted: true, restoring: true))
        XCTAssertEqual(hiddenAppsToSave(new: [], saved: [], trusted: true, restoring: true), [])
    }

    func testARestoringCloseSavesTheUnionOfSavedAndNew() {
        let new = hiddenAppsOnClose(inDrawer: ["c"], saved: ["a", "b"], restoring: true)
        XCTAssertEqual(hiddenAppsToSave(new: new, saved: ["a", "b"], trusted: true, restoring: true), ["a", "b", "c"])
    }

    func testOnlyAnOpenYouAskForForgetsTheHiddenApps() {
        XCTAssertTrue(shouldForgetHiddenApps(newState: .open, userInitiated: true))
        XCTAssertFalse(shouldForgetHiddenApps(newState: .open, userInitiated: false))
        XCTAssertFalse(shouldForgetHiddenApps(newState: .closed, userInitiated: true))
        XCTAssertFalse(shouldForgetHiddenApps(newState: .closed, userInitiated: false))
    }

    // MARK: - stackedSlotCount, crowdedHint

    private func slots(_ xs: [(CGFloat, CGFloat)]) -> [MenuBarSlot] { xs.map { MenuBarSlot(minX: $0.0, width: $0.1) } }

    func testStackedSlotsAreCountedFromARealDump() {
        // Six icons piled up beside the notch, within a few points of each other.
        let stacked = slots([(1182, 30), (1184, 30), (1188, 30), (1190, 30), (1196, 30), (1198, 30)])
        XCTAssertEqual(stackedSlotCount(stacked), 6)
        XCTAssertEqual(stackedSlotCount(stacked + slots([(1304, 22)])), 6)
    }

    func testSlotsEndToEndAreNotStacked() {
        XCTAssertEqual(stackedSlotCount(slots([(100, 30), (130, 30), (160, 22)])), 0)
        XCTAssertEqual(stackedSlotCount([]), 0)
    }

    func testOverlapWithinToleranceIsNotStackedButMoreIs() {
        XCTAssertEqual(stackedSlotCount(slots([(100, 30), (129, 30)])), 0)
        XCTAssertEqual(stackedSlotCount(slots([(100, 30), (125, 30)])), 2)
    }

    func testCrowdedHintIsEmptyForZeroAndWordsOtherwise() {
        XCTAssertTrue(crowdedHint(stackedCount: 0, drawerIsOpen: true).isEmpty)
        XCTAssertTrue(crowdedHint(stackedCount: 0, drawerIsOpen: false).isEmpty)
        let open = crowdedHint(stackedCount: 6, drawerIsOpen: true)
        XCTAssertEqual(open.count, 2)
        XCTAssertTrue(open.allSatisfy { !$0.isEmpty })
        XCTAssertTrue(crowdedHint(stackedCount: 6, drawerIsOpen: false)[0].hasPrefix("When Open"))
    }

    // MARK: - Laptop and two-display fixtures (December 30, 2026)
    //
    // Real positions from the notched MacBook (built-in 1512x982, macOS 27.3.1). The
    // x positions are from the Accessibility dumps; the widths are approximate (30pt for
    // an app icon, 32pt for `[`, which is 2pt longer than `]`), since only the stacking
    // matters to the logic under test.

    /// Open: Claude 1182, Finicky 1184, CleanShot X 1188, Google Drive 1190 and Tinycast 1196
    /// are piled up behind the notch, with `[` at 1198 stacked on top of them; `]` sits clear at 1304.
    private let laptopOpenOthers = [(1182, 30), (1184, 30), (1188, 30), (1190, 30), (1196, 30)]
        .map { MenuBarSlot(minX: CGFloat($0.0), width: CGFloat($0.1)) }
    private let laptopHandle = MenuBarSlot(minX: 1198, width: 32)
    private let laptopWall = MenuBarSlot(minX: 1304, width: 30)
    /// Closed: only Drawer's archive box is left in the bar, at 1291.
    private let laptopClosedFront = MenuBarSlot(minX: 1291, width: 25)

    func testTheStackedLaptopBarEndsInACrowdedRefusal() {
        let handleClear = isClear(laptopHandle, of: laptopOpenOthers + [laptopWall])
        let wallClear = isClear(laptopWall, of: laptopOpenOthers + [laptopHandle])
        XCTAssertFalse(handleClear)
        XCTAssertTrue(wallClear)
        // The only display is stacked, so it is chosen but not trusted.
        let chosen = chooseDisplay([(hasWall: true, bothClear: handleClear && wallClear)])
        XCTAssertEqual(chosen?.index, 0)
        XCTAssertEqual(chosen?.trusted, false)
        XCTAssertEqual(
            closeRefusal(handleMinX: laptopHandle.minX, wallMinX: laptopWall.minX, handleClear: handleClear, wallClear: wallClear),
            .crowded
        )
        XCTAssertFalse(shouldRetryClose(refusal: .crowded, sinceOpen: 0.5, retriedFor: 0))
        XCTAssertEqual(stackedSlotCount(laptopOpenOthers + [laptopHandle, laptopWall]), 6)
    }

    func testTheClosedLaptopBarHasNothingStacked() {
        XCTAssertTrue(isClear(laptopClosedFront, of: []))
        XCTAssertEqual(stackedSlotCount([laptopClosedFront]), 0)
    }

    func testTwoDisplaysChooseTheClearBarWhateverTheOrder() {
        let builtInStacked = (hasWall: true, bothClear: false)
        let externalClear = (hasWall: true, bothClear: true)
        XCTAssertEqual(chooseDisplay([builtInStacked, externalClear])?.index, 1)
        XCTAssertEqual(chooseDisplay([externalClear, builtInStacked])?.index, 0)
        XCTAssertEqual(chooseDisplay([builtInStacked, externalClear])?.trusted, true)
        // The external has no wall: fall back to the stacked built-in, untrusted.
        let externalWithoutWall = (hasWall: false, bothClear: false)
        XCTAssertEqual(chooseDisplay([builtInStacked, externalWithoutWall])?.index, 0)
        XCTAssertEqual(chooseDisplay([builtInStacked, externalWithoutWall])?.trusted, false)
    }

    func testDockingAndUndockingEachGetTheirOwnHandlePosition() {
        let undocked = displaySignature(screens: [(1512, 982, true)])
        let docked = displaySignature(screens: [(2560, 1440, false), (1512, 982, true)])
        XCTAssertEqual(undocked, "1512x982b")
        XCTAssertEqual(docked, "1512x982b,2560x1440")
        XCTAssertNotEqual(undocked, docked)
        let map = [undocked: 1164.0, docked: 600.0]
        XCTAssertEqual(handleSeed(signature: docked, map: map, current: 1164), .set(600))
        XCTAssertEqual(handleSeed(signature: undocked, map: map, current: 600), .set(1164))
        XCTAssertEqual(handleSeed(signature: displaySignature(screens: [(1920, 1080, false)]), map: map, current: 600), .keep)
    }

    // MARK: - assembledFrame

    func testAssembledFrameNeedsBothValuesAndAWidth() {
        let origin = CGPoint(x: 10, y: 0), size = CGSize(width: 30, height: 24)
        XCTAssertEqual(assembledFrame(origin: origin, size: size), CGRect(x: 10, y: 0, width: 30, height: 24))
        XCTAssertNil(assembledFrame(origin: nil, size: size))
        XCTAssertNil(assembledFrame(origin: origin, size: nil))
        XCTAssertNil(assembledFrame(origin: origin, size: CGSize(width: 0, height: 24)))
        XCTAssertNil(assembledFrame(origin: nil, size: nil))
    }

    // MARK: - per-display handle position

    func testDisplaySignatureBuiltInAlone() {
        XCTAssertEqual(displaySignature(screens: [(1512, 982, true)]), "1512x982b")
    }

    func testDisplaySignatureIsSortedAndOrderIndependent() {
        let a = displaySignature(screens: [(2560, 1440, false), (1512, 982, true)])
        XCTAssertEqual(a, "1512x982b,2560x1440")
        XCTAssertEqual(a, displaySignature(screens: [(1512, 982, true), (2560, 1440, false)]))
    }

    func testDisplaySignatureEmptyAndTwinExternals() {
        XCTAssertEqual(displaySignature(screens: []), "")
        XCTAssertEqual(displaySignature(screens: [(2560, 1440, false)]), displaySignature(screens: [(2560, 1440, false)]))
    }

    func testHandleSeedSetsForAKnownSetup() {
        XCTAssertEqual(handleSeed(signature: "A", map: ["A": 1164], current: 578), .set(1164))
        XCTAssertEqual(handleSeed(signature: "A", map: ["A": 1164], current: nil), .set(1164))
    }

    func testHandleSeedKeepsForAnUnknownSetup() {
        XCTAssertEqual(handleSeed(signature: "B", map: ["A": 1164], current: 578), .keep)
        XCTAssertEqual(handleSeed(signature: "B", map: [:], current: nil), .keep)
    }

    func testShouldBackUpOnlyTrustedMenuBarPositions() {
        XCTAssertTrue(shouldBackUp(trusted: true, derivedFromFrame: false))
        XCTAssertFalse(shouldBackUp(trusted: true, derivedFromFrame: true))
        XCTAssertFalse(shouldBackUp(trusted: false, derivedFromFrame: false))
        XCTAssertFalse(shouldBackUp(trusted: false, derivedFromFrame: true))
    }

    func testMigratedHandleBackups() {
        XCTAssertEqual(migratedHandleBackups(old: 1164, signature: "A", map: [:]), ["A": 1164])
        XCTAssertEqual(migratedHandleBackups(old: 1164, signature: "A", map: ["A": 500]), ["A": 500])
        XCTAssertEqual(migratedHandleBackups(old: 1164, signature: "B", map: ["A": 500]), ["A": 500, "B": 1164])
        XCTAssertEqual(migratedHandleBackups(old: nil, signature: "A", map: ["A": 500]), ["A": 500])
    }

    // MARK: - handleSeedPosition

    func testHandleKeepsTheMenuBarsPositionWhenItHasOne() {
        XCTAssertEqual(handleSeedPosition(current: 433, backup: 500), 433)
    }

    func testHandleUsesTheBackupWhenTheMenuBarLostItsPosition() {
        XCTAssertEqual(handleSeedPosition(current: nil, backup: 500), 500)
    }

    func testHandleHasNoPositionOnAFreshInstall() {
        XCTAssertNil(handleSeedPosition(current: nil, backup: nil))
    }

    // MARK: - canClose

    func testCanCloseWhenHandleIsLeftOfWall() {
        XCTAssertTrue(canClose(handleMinX: 100, wallMinX: 200))
    }

    func testCannotCloseWhenHandleIsRightOfWall() {
        XCTAssertFalse(canClose(handleMinX: 300, wallMinX: 200))
    }

    func testCannotCloseWhenPositionsAreEqual() {
        XCTAssertFalse(canClose(handleMinX: 200, wallMinX: 200))
    }

    func testCannotCloseWhenHandlePositionIsUnknown() {
        XCTAssertFalse(canClose(handleMinX: nil, wallMinX: 200))
    }

    func testCannotCloseWhenWallPositionIsUnknown() {
        XCTAssertFalse(canClose(handleMinX: 100, wallMinX: nil))
    }

    func testCannotCloseWhenBothPositionsAreUnknown() {
        XCTAssertFalse(canClose(handleMinX: nil, wallMinX: nil))
    }

    // MARK: - bracketRects

    private func assertOnPixelGrid(_ rects: [CGRect], scale: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        for rect in rects {
            for edge in [rect.minX, rect.maxX, rect.minY, rect.maxY] {
                let device = edge * scale
                XCTAssertEqual(device, device.rounded(), accuracy: 0.0001, "edge \(edge) at \(scale)x", file: file, line: line)
            }
        }
    }

    func testBracketEdgesOnPixelGridAt1x() {
        assertOnPixelGrid(bracketRects(opening: true, scale: 1), scale: 1)
        assertOnPixelGrid(bracketRects(opening: false, scale: 1), scale: 1)
    }

    func testBracketEdgesOnPixelGridAt2x() {
        assertOnPixelGrid(bracketRects(opening: true, scale: 2), scale: 2)
        assertOnPixelGrid(bracketRects(opening: false, scale: 2), scale: 2)
    }

    func testBracketStrokeIsTwoPixelsAt1xAndTwoPointsAt2x() {
        XCTAssertEqual(bracketRects(opening: true, scale: 1)[0].width, 2)
        XCTAssertEqual(bracketRects(opening: true, scale: 2)[0].width, 2)
    }

    func testClosingBracketMirrorsOpeningBracket() {
        for scale: CGFloat in [1, 2] {
            let opening = bracketRects(opening: true, scale: scale)
            let closing = bracketRects(opening: false, scale: scale)
            for (o, c) in zip(opening, closing) {
                XCTAssertEqual(c.minX, bracketSize.width - o.maxX, accuracy: 0.0001)
                XCTAssertEqual(c.minY, o.minY)
                XCTAssertEqual(c.size, o.size)
            }
        }
    }

    func testBracketStaysInsideCanvas() {
        let canvas = CGRect(origin: .zero, size: bracketSize)
        for scale: CGFloat in [1, 2, 3] {
            for rect in bracketRects(opening: true, scale: scale) + bracketRects(opening: false, scale: scale) {
                XCTAssertTrue(canvas.contains(rect))
            }
        }
    }

    // MARK: - seededFrontPosition

    func testSeededFrontPositionFollowsSavedWall() {
        XCTAssertEqual(seededFrontPosition(savedWallPosition: 433), 432)
    }

    func testNoSeedWithoutSavedWall() {
        XCTAssertNil(seededFrontPosition(savedWallPosition: nil))
    }

    // MARK: - allowedAppsOnRefresh

    func testRefreshKeepsAppsThatQuit() {
        let list = allowedAppsOnRefresh(previous: ["a", "b"], running: ["a", "c"], hidden: [])
        XCTAssertEqual(Set(list), ["a", "b", "c"])
        XCTAssertEqual(list.count, 3)
    }

    func testRefreshNeverAllowsHiddenApps() {
        let list = allowedAppsOnRefresh(previous: ["a", "h"], running: ["h", "c"], hidden: ["h"])
        XCTAssertEqual(Set(list), ["a", "c"])
    }

    func testARestartedAppNeedsNoNewAssertion() {
        let allowed = Set(allowedAppsOnRefresh(previous: ["a", "b"], running: ["a"], hidden: []))
        XCTAssertFalse(allowlistNeedsRefresh(allowed: allowed, running: ["a", "b"], hidden: []))
    }

    // MARK: - shouldRetryClose

    func testRetriesANotFoundJustAfterAnOpen() {
        XCTAssertTrue(shouldRetryClose(refusal: .notFound, sinceOpen: 0.2, retriedFor: 0))
        XCTAssertFalse(shouldRetryClose(refusal: .notFound, sinceOpen: 0.2, retriedFor: closeRetryWindow))
    }

    func testDoesNotRetryOtherCases() {
        XCTAssertFalse(shouldRetryClose(refusal: .misplaced, sinceOpen: 0.2, retriedFor: 0))
        XCTAssertFalse(shouldRetryClose(refusal: nil, sinceOpen: 0.2, retriedFor: 0))
        XCTAssertFalse(shouldRetryClose(refusal: .notFound, sinceOpen: 30, retriedFor: 0))
        XCTAssertFalse(shouldRetryClose(refusal: .notFound, sinceOpen: nil, retriedFor: 0))
    }

    // MARK: - menuBarCovers

    func testMenuBarCoversTheClockOnlyWhereItIs() {
        let clock = CGRect(x: 2400, y: 2, width: 80, height: 24)
        XCTAssertTrue(menuBarCovers(clock, menuBarFrames: [CGRect(x: 0, y: 0, width: 2560, height: 30)]))
        XCTAssertFalse(menuBarCovers(clock, menuBarFrames: [CGRect(x: 0, y: -30, width: 2560, height: 30)]))
    }

    func testMenuBarCoversAssumesYesWhenItCannotTell() {
        XCTAssertTrue(menuBarCovers(CGRect(x: 2400, y: 2, width: 80, height: 24), menuBarFrames: []))
    }

    // MARK: - shouldContinueRestore

    func testRestoreRunsOnlyIfNothingChangedSinceItStarted() {
        XCTAssertTrue(shouldContinueRestore(startedAtChange: 0, nowAtChange: 0))
        XCTAssertFalse(shouldContinueRestore(startedAtChange: 0, nowAtChange: 1))
    }

    // MARK: - shouldExplainReopen

    func testExplainsOnlyAFailureOfTheCloseTheUserJustMade() {
        XCTAssertTrue(shouldExplainReopen(lastChangeWasUserInitiated: true, causedByUserChange: true))
        XCTAssertFalse(shouldExplainReopen(lastChangeWasUserInitiated: true, causedByUserChange: false))
        XCTAssertFalse(shouldExplainReopen(lastChangeWasUserInitiated: false, causedByUserChange: true))
        XCTAssertFalse(shouldExplainReopen(lastChangeWasUserInitiated: false, causedByUserChange: false))
    }

    // MARK: - shouldAnimate

    func testAnimatesOnlyWhenNeitherSettingTurnsItOff() {
        XCTAssertTrue(shouldAnimate(reduceMotion: false, userDisabled: false))
        XCTAssertFalse(shouldAnimate(reduceMotion: false, userDisabled: true))
        XCTAssertFalse(shouldAnimate(reduceMotion: true, userDisabled: false))
        XCTAssertFalse(shouldAnimate(reduceMotion: true, userDisabled: true))
    }

    // MARK: - bounce

    func testBounceStartsAndEndsAtRest() {
        XCTAssertEqual(bounceScales.first, 1)
        XCTAssertEqual(bounceScales.last, 1)
    }

    func testBounceKeyTimesMatchScalesAndSpanTheDuration() {
        XCTAssertEqual(bounceKeyTimes.count, bounceScales.count)
        XCTAssertEqual(bounceKeyTimes.first, 0)
        XCTAssertEqual(bounceKeyTimes.last, 1)
        XCTAssertEqual(bounceKeyTimes, bounceKeyTimes.sorted())
    }

    func testBounceIsSubtle() {
        XCTAssertLessThan(bounceDuration, 0.5)
        for scale in bounceScales {
            XCTAssertGreaterThanOrEqual(scale, 0.8)
            XCTAssertLessThanOrEqual(scale, 1.15)
        }
    }

    // MARK: - clickAction

    func testRightClickShowsMenu() {
        XCTAssertEqual(clickAction(eventType: .rightMouseUp, modifiers: []), .showMenu)
    }

    func testControlClickShowsMenu() {
        XCTAssertEqual(clickAction(eventType: .leftMouseUp, modifiers: .control), .showMenu)
    }

    func testLeftClickToggles() {
        XCTAssertEqual(clickAction(eventType: .leftMouseUp, modifiers: []), .toggle)
    }

    func testPressWithoutEventToggles() {
        XCTAssertEqual(clickAction(eventType: nil, modifiers: []), .toggle)
    }

    func testKeyboardPressToggles() {
        XCTAssertEqual(clickAction(eventType: .keyDown, modifiers: []), .toggle)
    }

    // MARK: - isPlaced

    func testFrameInsideScreenButNotOnScreenIsNotPlaced() {
        let screen = CGRect(x: -1512, y: 0, width: 1512, height: 982)
        let frame = CGRect(x: -900, y: 0, width: 23, height: 24)
        XCTAssertTrue(isPlaced(frame, on: [screen]))
        XCTAssertTrue(isPlaced(frame, on: [screen], isOnScreen: true))
        XCTAssertFalse(isPlaced(frame, on: [screen], isOnScreen: false))
    }

    // MARK: - isNoOp

    func testUserRequestForCurrentStateIsNoOp() {
        XCTAssertTrue(isNoOp(current: .open, requested: .open, userInitiated: true))
        XCTAssertTrue(isNoOp(current: .closed, requested: .closed, userInitiated: true))
    }

    func testUserRequestForOtherStateIsNotNoOp() {
        XCTAssertFalse(isNoOp(current: .open, requested: .closed, userInitiated: true))
    }

    func testLaunchRestoreAlwaysApplies() {
        XCTAssertFalse(isNoOp(current: .open, requested: .open, userInitiated: false))
    }

    // MARK: - restoredState

    func testRestoredStateDefaultsToOpenWhenMissing() {
        XCTAssertEqual(restoredState(from: nil), .open)
    }

    func testRestoredStateDefaultsToOpenForUnknownValue() {
        XCTAssertEqual(restoredState(from: "bogus"), .open)
    }

    func testRestoredStateDefaultsToOpenForOldDesignValue() {
        XCTAssertEqual(restoredState(from: "collapsed"), .open)
    }

    func testRestoredStateRoundTripsOpen() {
        XCTAssertEqual(restoredState(from: DrawerState.open.rawValue), .open)
    }

    func testRestoredStateRoundTripsClosed() {
        XCTAssertEqual(restoredState(from: DrawerState.closed.rawValue), .closed)
    }

    // MARK: - isPlaced

    private let screens = [
        CGRect(x: 0, y: 0, width: 2560, height: 1440),
        CGRect(x: -1512, y: 0, width: 1512, height: 982),
    ]

    func testPlacedWhenInsideMainScreen() {
        XCTAssertTrue(isPlaced(CGRect(x: 1410, y: 1410, width: 24, height: 30), on: screens))
    }

    func testPlacedWhenInsideSecondaryScreen() {
        XCTAssertTrue(isPlaced(CGRect(x: -757, y: 952, width: 32, height: 30), on: screens))
    }

    func testNotPlacedWhenHeightIsZero() {
        XCTAssertFalse(isPlaced(CGRect(x: 0, y: 0, width: 24, height: 0), on: screens))
    }

    func testNotPlacedWhenBelowEveryScreen() {
        XCTAssertFalse(isPlaced(CGRect(x: 0, y: -30, width: 24, height: 30), on: screens))
    }

    func testNotPlacedWhenOffTheRightEdge() {
        XCTAssertFalse(isPlaced(CGRect(x: 2550, y: 1410, width: 24, height: 30), on: screens))
    }

    func testNotPlacedWithNoScreens() {
        XCTAssertFalse(isPlaced(CGRect(x: 1410, y: 1410, width: 24, height: 30), on: []))
    }

    // MARK: - notchFit

    /// Tom's MacBook with the drawer open (x positions from the window list): the handle
    /// and two drawer icons are hidden, three drawer icons fit, then `]` and two more.
    private let macBook: [MenuBarWindow] = [
        MenuBarWindow(minX: -900, width: 23, isOnScreen: false),   // [
        MenuBarWindow(minX: -877, width: 35, isOnScreen: false),
        MenuBarWindow(minX: -842, width: 38, isOnScreen: false),
        MenuBarWindow(minX: -734, width: 32, isOnScreen: true),
        MenuBarWindow(minX: -702, width: 38, isOnScreen: true),
        MenuBarWindow(minX: -664, width: 34, isOnScreen: true),
        MenuBarWindow(minX: -454, width: 23, isOnScreen: true),    // ]
        MenuBarWindow(minX: -431, width: 38, isOnScreen: true),
        MenuBarWindow(minX: -393, width: 42, isOnScreen: true),
    ]

    func testDrawerPartlyHiddenCountsVisibleDrawerIcons() {
        XCTAssertEqual(notchFit(items: macBook, handleMinX: -900, wallMinX: -454), .drawerPartlyHidden(visible: 3))
    }

    func testMatchesWithinTolerance() {
        XCTAssertEqual(notchFit(items: macBook, handleMinX: -902, wallMinX: -456), .drawerPartlyHidden(visible: 3))
    }

    func testAllFitWhenHandleIsShowing() {
        let items = macBook.map { MenuBarWindow(minX: $0.minX, width: $0.width, isOnScreen: true) }
        XCTAssertEqual(notchFit(items: items, handleMinX: -900, wallMinX: -454), .allFit)
    }

    func testNoDrawerIconsFit() {
        let items = macBook.map { MenuBarWindow(minX: $0.minX, width: $0.width, isOnScreen: $0.minX >= -454) }
        XCTAssertEqual(notchFit(items: items, handleMinX: -900, wallMinX: -454), .drawerPartlyHidden(visible: 0))
    }

    func testOutsideDoesNotFitWhenWallIsHidden() {
        let items = macBook.map { MenuBarWindow(minX: $0.minX, width: $0.width, isOnScreen: $0.minX > -454) }
        XCTAssertEqual(notchFit(items: items, handleMinX: -900, wallMinX: -454), .outsideDoesNotFit)
    }

    func testClosedDrawerFitsWhenFrontIsShowing() {
        XCTAssertEqual(notchFit(items: macBook, handleMinX: nil, wallMinX: -454), .allFit)
    }

    func testClosedDrawerOutsideDoesNotFitWhenFrontIsHidden() {
        XCTAssertEqual(notchFit(items: macBook, handleMinX: nil, wallMinX: -1200), .outsideDoesNotFit)
    }

    func testUnknownWallSaysNothing() {
        XCTAssertEqual(notchFit(items: macBook, handleMinX: -900, wallMinX: nil), .allFit)
    }

    func testRightEdgeOffsetRoundTripsAcrossDisplays() {
        // `]` at x 2104 on a 2560pt display maps to x -456 on a display ending at x 0.
        let offset = offsetFromRightEdge(itemMinX: 2104, screenMaxX: 2560)
        XCTAssertEqual(minX(atOffsetFromRightEdge: offset, screenMaxX: 0), -456)
    }

    func testWorstPicksMostSeriousResult() {
        XCTAssertEqual(worst([]), .allFit)
        XCTAssertEqual(worst([.allFit, .drawerPartlyHidden(visible: 5), .drawerPartlyHidden(visible: 2)]), .drawerPartlyHidden(visible: 2))
        XCTAssertEqual(worst([.drawerPartlyHidden(visible: 2), .outsideDoesNotFit]), .outsideDoesNotFit)
    }

    // MARK: - notchHint

    func testNoHintWhenEverythingFits() {
        XCTAssertEqual(notchHint(for: .allFit), [])
    }

    func testHintForManyVisibleIcons() {
        XCTAssertEqual(notchHint(for: .drawerPartlyHidden(visible: 8)), [
            "Only the 8 Icons Nearest ] Fit Beside the Notch",
            "⌘-Drag Your Favorites Next to ]",
        ])
    }

    func testHintForOneVisibleIcon() {
        XCTAssertEqual(notchHint(for: .drawerPartlyHidden(visible: 1)).first, "Only the Icon Nearest ] Fits Beside the Notch")
    }

    func testHintWhenNoDrawerIconsFit() {
        XCTAssertEqual(notchHint(for: .drawerPartlyHidden(visible: 0)).first, "No Drawer Icons Fit Beside the Notch")
    }

    func testWarningWhenOutsideDoesNotFit() {
        XCTAssertEqual(notchHint(for: .outsideDoesNotFit), [
            "Too Many Icons Outside the Drawer to Fit Beside the Notch",
            "⌘-Drag Some Icons Into the Drawer",
        ])
    }

    func testWarningOutranksPartlyHidden() {
        XCTAssertEqual(worst([.drawerPartlyHidden(visible: 3), .outsideDoesNotFit, .allFit]), .outsideDoesNotFit)
    }

    // MARK: - notch hint while closed

    func testClosedHintDescribesTheOpenDrawer() {
        XCTAssertEqual(notchHint(for: .drawerPartlyHidden(visible: 8), drawerIsOpen: false), [
            "When Open, Only the 8 Icons Nearest ] Fit Beside the Notch",
            "Open the Drawer and ⌘-Drag Your Favorites Next to ]",
        ])
        XCTAssertEqual(notchHint(for: .drawerPartlyHidden(visible: 1), drawerIsOpen: false).first, "When Open, Only the Icon Nearest ] Fits Beside the Notch")
        XCTAssertEqual(notchHint(for: .drawerPartlyHidden(visible: 0), drawerIsOpen: false).first, "When Open, No Drawer Icons Fit Beside the Notch")
    }

    func testNothingToExplainWithoutANotch() {
        XCTAssertEqual(notchFitToExplain(hasNotch: false, state: .closed, current: .allFit, lastOpen: .drawerPartlyHidden(visible: 8)), .allFit)
        XCTAssertEqual(notchFitToExplain(hasNotch: false, state: .open, current: .outsideDoesNotFit, lastOpen: nil), .allFit)
    }

    func testOpenDrawerExplainsCurrentMeasurement() {
        XCTAssertEqual(notchFitToExplain(hasNotch: true, state: .open, current: .drawerPartlyHidden(visible: 8), lastOpen: .drawerPartlyHidden(visible: 3)), .drawerPartlyHidden(visible: 8))
    }

    func testClosedDrawerExplainsLastOpenMeasurement() {
        XCTAssertEqual(notchFitToExplain(hasNotch: true, state: .closed, current: .allFit, lastOpen: .drawerPartlyHidden(visible: 8)), .drawerPartlyHidden(visible: 8))
        XCTAssertEqual(notchFitToExplain(hasNotch: true, state: .closed, current: .allFit, lastOpen: nil), .allFit)
    }

    func testOutsideWarningWinsWhenClosed() {
        XCTAssertEqual(notchFitToExplain(hasNotch: true, state: .closed, current: .outsideDoesNotFit, lastOpen: .drawerPartlyHidden(visible: 8)), .outsideDoesNotFit)
    }

    func testUnmeasuredOpenDrawerFallsBackToLastMeasurement() {
        XCTAssertEqual(notchFitToExplain(hasNotch: true, state: .open, current: nil, lastOpen: .drawerPartlyHidden(visible: 8)), .drawerPartlyHidden(visible: 8))
        XCTAssertEqual(notchFitToExplain(hasNotch: true, state: .open, current: nil, lastOpen: nil), .allFit)
    }

    // MARK: - Allowlist (macOS 27)

    func testAllowlistStartsWithMacOS27() {
        XCTAssertFalse(usesMenuBarAllowlist(majorVersion: 26))
        XCTAssertTrue(usesMenuBarAllowlist(majorVersion: 27))
        XCTAssertTrue(usesMenuBarAllowlist(majorVersion: 28))
    }

    private func slot(_ minX: CGFloat, _ width: CGFloat) -> MenuBarSlot {
        MenuBarSlot(minX: minX, width: width)
    }

    func testAStackedSlotIsNotClear() {
        XCTAssertFalse(isClear(slot(617, 32), of: [slot(617, 28), slot(620, 25)]))
        XCTAssertTrue(isClear(slot(1440, 17), of: [slot(1407, 25), slot(1465, 38)]))
    }

    func testDrawerSlotsAreToldApartByWidth() {
        let slots = [slot(1407, 25), slot(1969, 23), slot(1992, 32)]
        XCTAssertEqual(uniqueSlot(width: 25, among: slots), slot(1407, 25))
        XCTAssertEqual(uniqueSlot(width: 23, among: slots), slot(1969, 23))
        XCTAssertNil(uniqueSlot(width: 40, among: slots))
    }

    func testAClosedWallShowingTheArchiveBoxIsToldApartFromTheHandle() {
        // Closed on macOS 27: `]` shows the archive box, 35 wide; the handle is 7 + 2 wide
        // and hidden. Each width still picks exactly one slot.
        let slots = [slot(1378, 9), slot(2039, 35), slot(1500, 32)]
        XCTAssertEqual(uniqueSlot(width: 35, among: slots), slot(2039, 35))
        XCTAssertEqual(uniqueSlot(width: 9, among: slots), slot(1378, 9))
    }

    func testMatchingWidthsAreAmbiguous() {
        XCTAssertNil(uniqueSlot(width: 23, among: [slot(1409, 23), slot(1969, 23)]))
    }

    func testOwnersBetweenTheBracketsInOrder() {
        // Measured on macOS 27: `[` at 1407, `]` at 1969.
        let slots: [(slot: MenuBarSlot, owner: String)] = [
            (slot(1300, 30), "outside"),
            (slot(1407, 25), "drawer"),
            (slot(1465, 38), "vpn"),
            (slot(1440, 17), "system"),
            (slot(1503, 40), "notes"),
            (slot(1543, 38), "vpn"),
            (slot(1969, 23), "drawer"),
            (slot(1992, 38), "brightness"),
        ]
        XCTAssertEqual(owners(between: slot(1407, 25), and: slot(1969, 23), in: slots), ["system", "vpn", "notes"])
    }

    func testNoOwnersInAnEmptyDrawer() {
        let slots: [(slot: MenuBarSlot, owner: String)] = [(slot(1300, 30), "outside"), (slot(1992, 38), "brightness")]
        XCTAssertEqual(owners(between: slot(1407, 25), and: slot(1432, 23), in: slots), [])
    }

    func testAllowedAppsLeaveOutTheDrawersApps() {
        XCTAssertEqual(
            allowedApps(running: ["a", "drawer", "b", "a", "c"], hidden: ["b"]),
            ["a", "drawer", "c"]
        )
    }

    func testAllowlistRefreshesForANewApp() {
        XCTAssertTrue(allowlistNeedsRefresh(allowed: ["a"], running: ["a", "new"], hidden: ["b"]))
    }

    func testAllowlistKeepsItsAssertionWhenNothingIsNew() {
        XCTAssertFalse(allowlistNeedsRefresh(allowed: ["a", "c"], running: ["a", "b", "a"], hidden: ["b"]))
        XCTAssertFalse(allowlistNeedsRefresh(allowed: ["a", "gone"], running: ["a"], hidden: []))
    }

    // MARK: - Notification Center pass-through

    func testPassesThroughOnlyAClockClickWhileClosedWithTheAllowlist() {
        XCTAssertTrue(shouldPassThrough(state: .closed, usesAllowlist: true, phase: .idle, clickIsOnClock: true))
        XCTAssertFalse(shouldPassThrough(state: .open, usesAllowlist: true, phase: .idle, clickIsOnClock: true))
        XCTAssertFalse(shouldPassThrough(state: .closed, usesAllowlist: false, phase: .idle, clickIsOnClock: true))
        XCTAssertFalse(shouldPassThrough(state: .closed, usesAllowlist: true, phase: .idle, clickIsOnClock: false))
    }

    func testIgnoresClockClicksWhilePassingThrough() {
        XCTAssertFalse(shouldPassThrough(state: .closed, usesAllowlist: true, phase: .open, clickIsOnClock: true))
        XCTAssertFalse(shouldPassThrough(state: .closed, usesAllowlist: true, phase: .waiting(elapsed: 0.2), clickIsOnClock: true))
    }

    func testWaitingMovesToOpenWhenNotificationCenterAppears() {
        XCTAssertEqual(passThroughStep(.waiting(elapsed: 0), notificationCenterOpen: true, interval: 0.2), .keepWatching(.open))
    }

    func testWaitingKeepsCountingUntilTheTimeout() {
        XCTAssertEqual(passThroughStep(.waiting(elapsed: 0), notificationCenterOpen: false, interval: 0.2), .keepWatching(.waiting(elapsed: 0.2)))
        XCTAssertEqual(passThroughStep(.waiting(elapsed: passThroughOpenTimeout - 0.2), notificationCenterOpen: false, interval: 0.2), .restore)
    }

    func testRestoresWhenNotificationCenterCloses() {
        XCTAssertEqual(passThroughStep(.open, notificationCenterOpen: true, interval: 0.2), .keepWatching(.open))
        XCTAssertEqual(passThroughStep(.open, notificationCenterOpen: false, interval: 0.2), .restore)
    }

    func testIdleNeverRestores() {
        XCTAssertEqual(passThroughStep(.idle, notificationCenterOpen: false, interval: 0.2), .keepWatching(.idle))
    }

    func testAppKitPointConvertsToTopLeftSpace() {
        // The clock click the experiment logged at (2474, 15) on a 1440pt-tall main display.
        XCTAssertEqual(topLeftPoint(fromAppKit: CGPoint(x: 2474, y: 1425), mainDisplayMaxY: 1440), CGPoint(x: 2474, y: 15))
    }

    func testClockHitTestingAcrossDisplays() {
        let clocks = [CGRect(x: 2383, y: 0, width: 177, height: 30), CGRect(x: -151.5, y: 477, width: 131.5, height: 39)]
        XCTAssertTrue(isClockClick(at: CGPoint(x: 2474, y: 15), clockFrames: clocks))
        XCTAssertTrue(isClockClick(at: CGPoint(x: -100, y: 490), clockFrames: clocks))
        XCTAssertFalse(isClockClick(at: CGPoint(x: 147, y: 184), clockFrames: clocks))
        XCTAssertFalse(isClockClick(at: CGPoint(x: 2474, y: 15), clockFrames: []))
    }

    func testPressDelayClearsTheMeasuredThreshold() {
        // Presses within 50 ms of the release were ignored; 100 ms and later worked.
        XCTAssertGreaterThanOrEqual(passThroughPressDelay, 0.2)
        XCTAssertLessThan(passThroughPressDelay + passThroughRetryAfter, passThroughOpenTimeout)
    }

    func testRetriesThePressOnceAfterWaiting() {
        XCTAssertFalse(shouldRetryPress(.waiting(elapsed: 0.6), sincePress: 0.3, alreadyRetried: false))
        XCTAssertTrue(shouldRetryPress(.waiting(elapsed: 2.0), sincePress: passThroughRetryAfter, alreadyRetried: false))
        XCTAssertFalse(shouldRetryPress(.waiting(elapsed: 2.0), sincePress: 2.0, alreadyRetried: true))
    }

    func testNeverRetriesBeforeTheFirstPressHasRun() {
        // A slow menu bar can hold the press back; the time since the click is not enough.
        XCTAssertFalse(shouldRetryPress(.waiting(elapsed: 2.5), sincePress: nil, alreadyRetried: false))
    }

    func testNeverRetriesOnceNotificationCenterIsOpenOrIdle() {
        XCTAssertFalse(shouldRetryPress(.open, sincePress: 5, alreadyRetried: false))
        XCTAssertFalse(shouldRetryPress(.idle, sincePress: 5, alreadyRetried: false))
    }

    // MARK: - shouldWalkForClocks

    func testNoClockWalkWhenTheCloseReadFoundThemAll() {
        XCTAssertFalse(shouldWalkForClocks(cached: 1, displays: 1, displaysChanged: false))
        XCTAssertFalse(shouldWalkForClocks(cached: 2, displays: 2, displaysChanged: false))
    }

    func testClockWalkWhenAClockWasNotFound() {
        XCTAssertTrue(shouldWalkForClocks(cached: 0, displays: 1, displaysChanged: false))
        XCTAssertTrue(shouldWalkForClocks(cached: 1, displays: 2, displaysChanged: false))
    }

    func testClockWalkWhenDisplaysChanged() {
        XCTAssertTrue(shouldWalkForClocks(cached: 1, displays: 1, displaysChanged: true))
    }

    func testClockWalkWhenNothingWasRead() {
        XCTAssertTrue(shouldWalkForClocks(cached: 0, displays: 0, displaysChanged: false))
    }

    // MARK: - debounceDecision

    func testDebounceWaitsWhileEventsKeepComing() {
        XCTAssertEqual(debounceDecision(sinceFirstEvent: 0, sinceLastEvent: 0), .wait)
        XCTAssertEqual(debounceDecision(sinceFirstEvent: 0.2, sinceLastEvent: 0.2), .wait)
        XCTAssertEqual(debounceDecision(sinceFirstEvent: 1.5, sinceLastEvent: 0.1), .wait)
    }

    func testDebounceFiresAfterQuiet() {
        XCTAssertEqual(debounceDecision(sinceFirstEvent: 0.4, sinceLastEvent: 0.4), .fire)
    }

    func testDebounceFiresAtMaximumWait() {
        XCTAssertEqual(debounceDecision(sinceFirstEvent: 2.0, sinceLastEvent: 0.1), .fire)
    }

    // MARK: - shouldAbandonClockRefresh

    func testClockRefreshStepsAsideForAQueuedRead() {
        XCTAssertTrue(shouldAbandonClockRefresh(closeOrRestoreQueued: true, displaysChangedSince: false))
        XCTAssertTrue(shouldAbandonClockRefresh(closeOrRestoreQueued: true, displaysChangedSince: true))
    }

    func testClockRefreshContinuesWhenNothingIsWaiting() {
        XCTAssertFalse(shouldAbandonClockRefresh(closeOrRestoreQueued: false, displaysChangedSince: false))
    }

    func testClockRefreshIsAbandonedWhenStale() {
        XCTAssertTrue(shouldAbandonClockRefresh(closeOrRestoreQueued: false, displaysChangedSince: true))
    }

    // MARK: - shouldWriteNotchDefaults

    func testShouldWriteNotchDefaultsIsFalseWhenNothingChanged() {
        XCTAssertFalse(shouldWriteNotchDefaults(storedVisible: 3, storedDisplays: "a", newVisible: 3, newDisplays: "a"))
        XCTAssertFalse(shouldWriteNotchDefaults(storedVisible: nil, storedDisplays: "a", newVisible: nil, newDisplays: "a"))
    }

    func testShouldWriteNotchDefaultsIsTrueWhenAnythingChanged() {
        XCTAssertTrue(shouldWriteNotchDefaults(storedVisible: 3, storedDisplays: "a", newVisible: 2, newDisplays: "a"))
        XCTAssertTrue(shouldWriteNotchDefaults(storedVisible: nil, storedDisplays: nil, newVisible: 3, newDisplays: "a"))
        XCTAssertTrue(shouldWriteNotchDefaults(storedVisible: 3, storedDisplays: "a", newVisible: nil, newDisplays: "a"))
        XCTAssertTrue(shouldWriteNotchDefaults(storedVisible: 3, storedDisplays: "a", newVisible: 3, newDisplays: "b"))
    }

    // MARK: - isBannerOnly

    func testBannerOnlyWhenListHoldsJustAlertStacks() {
        XCTAssertTrue(isBannerOnly(listItems: ["AXNotificationCenterAlertStack"]))
        XCTAssertTrue(isBannerOnly(listItems: ["AXNotificationCenterAlertStack", "AXNotificationCenterAlertStack"]))
    }

    func testPanelWhenListHasMoreThanAlertStacks() {
        XCTAssertFalse(isBannerOnly(listItems: ["AXNotificationCenterAlertStack", "AXHeading", "AXButton", "AXNotificationCenterBanner"]))
        XCTAssertFalse(isBannerOnly(listItems: ["AXHeading"]))
    }

    func testEmptyListCountsAsPanel() {
        XCTAssertFalse(isBannerOnly(listItems: []))
    }

    // MARK: - isNotificationCenterPanel

    func testNotificationCenterPanelIsFoundWhateverItsLayer() {
        let displays = [CGSize(width: 2560, height: 1440), CGSize(width: 1800, height: 1169)]
        XCTAssertTrue(isNotificationCenterPanel(owner: "Notification Center", size: CGSize(width: 2560, height: 1440), displaySizes: displays))
        XCTAssertTrue(isNotificationCenterPanel(owner: "Notification Center", size: CGSize(width: 1800, height: 1169), displaySizes: displays))
    }

    func testNotificationCenterBannersAndOtherAppsAreNotThePanel() {
        let displays = [CGSize(width: 2560, height: 1440)]
        XCTAssertFalse(isNotificationCenterPanel(owner: "Notification Center", size: CGSize(width: 360, height: 80), displaySizes: displays))
        XCTAssertFalse(isNotificationCenterPanel(owner: "Dock", size: CGSize(width: 2560, height: 1440), displaySizes: displays))
        XCTAssertFalse(isNotificationCenterPanel(owner: nil, size: CGSize(width: 2560, height: 1440), displaySizes: displays))
        XCTAssertFalse(isNotificationCenterPanel(owner: "Notification Center", size: CGSize(width: 2560, height: 1440), displaySizes: []))
    }

    // MARK: - crowdedNotice

    func testCrowdedNoticeSaysWhatIsWrongWhatToDoAndWhereToReadMore() {
        let notice = crowdedNotice()
        XCTAssertEqual(notice.lines, ["Not Enough Room in the Menu Bar", "Quit Some Apps, Then Try Again"])
        XCTAssertEqual(notice.help?.title, "Why Can't I Close the Drawer…")
        XCTAssertEqual(notice.help?.url.host, "pressware.co")
        XCTAssertEqual(notice.help?.url.path, "/apps/drawer/menu-bar-full.html")
    }

    func testPlainNoticesHaveOneLineAndNoHelpItem() {
        let notice = MenuNotice("Move [ to the Left of ] to Use the Drawer")
        XCTAssertEqual(notice.lines.count, 1)
        XCTAssertNil(notice.help)
    }

    func testOnlyACrowdedRefusalSkipsTheBeep() {
        XCTAssertFalse(shouldBeepOnRefusal(.crowded))
        XCTAssertTrue(shouldBeepOnRefusal(.misplaced))
        XCTAssertTrue(shouldBeepOnRefusal(.notFound))
    }
}
