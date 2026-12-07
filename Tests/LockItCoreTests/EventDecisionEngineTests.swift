import XCTest
@testable import LockItCore

final class EventDecisionEngineTests: XCTestCase {
    private let defaultPolicyLocked = TapPolicySnapshot(
        state: .locked,
        strictInputLock: false,
        defaultMode: .watch,
        lockHotkey: .defaultLock,
        blurLockHotkey: .defaultBlurLock
    )

    func testUnlockedNormalEventsPassThrough() {
        let policy = TapPolicySnapshot(state: .unlocked, strictInputLock: false)
        let key = EventInspection(category: .keyDown, sourceUnixPID: 0, keyCode: 0, modifiers: [])
        let click = EventInspection(category: .mouseClick, sourceUnixPID: 0)
        XCTAssertEqual(EventDecisionEngine.decide(event: key, policy: policy), .passThrough)
        XCTAssertEqual(EventDecisionEngine.decide(event: click, policy: policy), .passThrough)
    }

    func testUnlockedHotkeysTriggerLockModesAndIgnoreAutoRepeat() {
        let policy = TapPolicySnapshot(state: .unlocked, strictInputLock: false, defaultMode: .watch)
        let lockChord = EventInspection(
            category: .keyDown,
            sourceUnixPID: 0,
            keyCode: HotkeySpec.defaultLock.keyCode,
            modifiers: HotkeySpec.defaultLock.modifiers
        )
        let repeatLockChord = EventInspection(
            category: .keyDown,
            sourceUnixPID: 0,
            keyCode: HotkeySpec.defaultLock.keyCode,
            modifiers: HotkeySpec.defaultLock.modifiers,
            isAutoRepeat: true
        )
        let blurChord = EventInspection(
            category: .keyDown,
            sourceUnixPID: 0,
            keyCode: HotkeySpec.defaultBlurLock.keyCode,
            modifiers: HotkeySpec.defaultBlurLock.modifiers
        )
        XCTAssertEqual(EventDecisionEngine.decide(event: lockChord, policy: policy), .triggerLock(mode: .watch))
        XCTAssertEqual(EventDecisionEngine.decide(event: repeatLockChord, policy: policy), .passThrough)
        XCTAssertEqual(EventDecisionEngine.decide(event: blurChord, policy: policy), .triggerLock(mode: .blur))
    }

    func testLockedBlocksPhysicalInputsAndCountsSignificantTamper() {
        let keyDown = EventInspection(category: .keyDown, sourceUnixPID: 0, keyCode: 0, modifiers: [])
        let mouseClick = EventInspection(category: .mouseClick, sourceUnixPID: 0)
        let gesture = EventInspection(category: .gesture, sourceUnixPID: 0)
        let sysKey = EventInspection(category: .systemDefined, sourceUnixPID: 0)
        let mouseMove = EventInspection(category: .mouseMove, sourceUnixPID: 0)
        let scroll = EventInspection(category: .scroll, sourceUnixPID: 0)

        XCTAssertEqual(EventDecisionEngine.decide(event: keyDown, policy: defaultPolicyLocked), .block(countAsTamper: true))
        XCTAssertEqual(EventDecisionEngine.decide(event: mouseClick, policy: defaultPolicyLocked), .block(countAsTamper: true))
        XCTAssertEqual(EventDecisionEngine.decide(event: gesture, policy: defaultPolicyLocked), .block(countAsTamper: true))
        XCTAssertEqual(EventDecisionEngine.decide(event: sysKey, policy: defaultPolicyLocked), .block(countAsTamper: true))
        XCTAssertEqual(EventDecisionEngine.decide(event: mouseMove, policy: defaultPolicyLocked), .block(countAsTamper: false))
        XCTAssertEqual(EventDecisionEngine.decide(event: scroll, policy: defaultPolicyLocked), .block(countAsTamper: false))
    }

    func testLockedAllowsSyntheticEventsWhenNotStrict() {
        let agentClick = EventInspection(category: .mouseClick, sourceUnixPID: 4242)
        let agentKey = EventInspection(category: .keyDown, sourceUnixPID: 4242, keyCode: 36, modifiers: [])
        let agentMove = EventInspection(category: .mouseMove, sourceUnixPID: 4242)

        XCTAssertEqual(EventDecisionEngine.decide(event: agentClick, policy: defaultPolicyLocked), .passThrough)
        XCTAssertEqual(EventDecisionEngine.decide(event: agentKey, policy: defaultPolicyLocked), .passThrough)
        XCTAssertEqual(EventDecisionEngine.decide(event: agentMove, policy: defaultPolicyLocked), .passThrough)
    }

    func testLockedBlocksKnownRemapperEvenWhenNonStrict() {
        let remappedKey = EventInspection(category: .keyDown, sourceUnixPID: 777, keyCode: 0, modifiers: [], isKnownRemapper: true)
        let remappedClick = EventInspection(category: .mouseClick, sourceUnixPID: 777, isKnownRemapper: true)
        let remappedUnlock = EventInspection(
            category: .keyDown,
            sourceUnixPID: 777,
            keyCode: HotkeySpec.defaultLock.keyCode,
            modifiers: HotkeySpec.defaultLock.modifiers,
            isKnownRemapper: true
        )

        XCTAssertEqual(EventDecisionEngine.decide(event: remappedKey, policy: defaultPolicyLocked), .block(countAsTamper: true))
        XCTAssertEqual(EventDecisionEngine.decide(event: remappedClick, policy: defaultPolicyLocked), .block(countAsTamper: true))
        XCTAssertEqual(EventDecisionEngine.decide(event: remappedUnlock, policy: defaultPolicyLocked), .block(countAsTamper: true))
        XCTAssertTrue(EventDecisionEngine.isKnownRemapperProcess(nameOrPath: "/Applications/BetterTouchTool.app/Contents/MacOS/BetterTouchTool"))
        XCTAssertTrue(EventDecisionEngine.isKnownRemapperProcess(nameOrPath: "logioptionsplus_agent"))
        XCTAssertFalse(EventDecisionEngine.isKnownRemapperProcess(nameOrPath: "/usr/bin/python3"))
    }

    func testLockedStrictModeBlocksSyntheticEventsToo() {
        let strictPolicy = TapPolicySnapshot(state: .locked, strictInputLock: true)
        let agentClick = EventInspection(category: .mouseClick, sourceUnixPID: 9999)
        let agentKey = EventInspection(category: .keyDown, sourceUnixPID: 9999, keyCode: 12, modifiers: [])

        XCTAssertEqual(EventDecisionEngine.decide(event: agentClick, policy: strictPolicy), .block(countAsTamper: false))
        XCTAssertEqual(EventDecisionEngine.decide(event: agentKey, policy: strictPolicy), .block(countAsTamper: false))
    }

    func testLockedUnlockHotkeyTriggersAuthOnlyForPhysicalNonRepeatOutsideGrace() {
        let physicalUnlock = EventInspection(
            category: .keyDown,
            sourceUnixPID: 0,
            keyCode: HotkeySpec.defaultLock.keyCode,
            modifiers: HotkeySpec.defaultLock.modifiers
        )
        let repeatUnlock = EventInspection(
            category: .keyDown,
            sourceUnixPID: 0,
            keyCode: HotkeySpec.defaultLock.keyCode,
            modifiers: HotkeySpec.defaultLock.modifiers,
            isAutoRepeat: true
        )
        let syntheticUnlock = EventInspection(
            category: .keyDown,
            sourceUnixPID: 5555,
            keyCode: HotkeySpec.defaultLock.keyCode,
            modifiers: HotkeySpec.defaultLock.modifiers
        )

        XCTAssertEqual(EventDecisionEngine.decide(event: physicalUnlock, policy: defaultPolicyLocked), .triggerUnlockAuth)
        XCTAssertEqual(EventDecisionEngine.decide(event: repeatUnlock, policy: defaultPolicyLocked), .block(countAsTamper: false))
        XCTAssertEqual(EventDecisionEngine.decide(event: syntheticUnlock, policy: defaultPolicyLocked), .passThrough)

        let gracePolicy = TapPolicySnapshot(
            state: .locked,
            strictInputLock: false,
            isLockReleaseGraceActive: true
        )
        XCTAssertEqual(EventDecisionEngine.decide(event: physicalUnlock, policy: gracePolicy), .block(countAsTamper: false))
    }

    func testLockedAllowsMatchingReleaseOfKeysAndModifiersHeldAtLockTime() {
        let policy = TapPolicySnapshot(
            state: .locked,
            strictInputLock: false,
            isLockReleaseGraceActive: true,
            heldKeysAtLockTime: [HotkeySpec.defaultLock.keyCode],
            heldModifiersAtLockTime: [.control, .option, .command]
        )

        let releaseL = EventInspection(category: .keyUp, sourceUnixPID: 0, keyCode: HotkeySpec.defaultLock.keyCode, modifiers: [.control, .option, .command])
        let releaseOtherKey = EventInspection(category: .keyUp, sourceUnixPID: 0, keyCode: 0, modifiers: [])
        let releasePartialMods = EventInspection(category: .flagsChanged, sourceUnixPID: 0, modifiers: [.control, .command])
        let releaseAllMods = EventInspection(category: .flagsChanged, sourceUnixPID: 0, modifiers: [])
        let pressNewShiftMod = EventInspection(category: .flagsChanged, sourceUnixPID: 0, modifiers: [.shift])

        XCTAssertEqual(EventDecisionEngine.decide(event: releaseL, policy: policy), .passThrough)
        XCTAssertEqual(EventDecisionEngine.decide(event: releaseOtherKey, policy: policy), .block(countAsTamper: false))
        XCTAssertEqual(EventDecisionEngine.decide(event: releasePartialMods, policy: policy), .passThrough)
        XCTAssertEqual(EventDecisionEngine.decide(event: releaseAllMods, policy: policy), .passThrough)
        XCTAssertEqual(EventDecisionEngine.decide(event: pressNewShiftMod, policy: policy), .block(countAsTamper: false))
    }

    func testAuthenticatingGatesTypingOnSecureInputAndBlocksShortcutsAndOutsideClicks() {
        let authPolicy = TapPolicySnapshot(state: .authenticating, strictInputLock: false)

        // Secure Input active: printable password chars & Option+printable pass through
        let plainCharSecure = EventInspection(category: .keyDown, sourceUnixPID: 0, keyCode: 0, modifiers: [], isSecureInputActive: true)
        let shiftedCharSecure = EventInspection(category: .keyDown, sourceUnixPID: 0, keyCode: 0, modifiers: [.shift], isSecureInputActive: true)
        let optCharSecure = EventInspection(category: .keyDown, sourceUnixPID: 0, keyCode: 0, modifiers: [.option], isSecureInputActive: true)
        XCTAssertEqual(EventDecisionEngine.decide(event: plainCharSecure, policy: authPolicy), .passThrough)
        XCTAssertEqual(EventDecisionEngine.decide(event: shiftedCharSecure, policy: authPolicy), .passThrough)
        XCTAssertEqual(EventDecisionEngine.decide(event: optCharSecure, policy: authPolicy), .passThrough)

        // Secure Input INACTIVE: plain printable keyDown is blocked to prevent password leak,
        // while dialog control keys (Esc, Return, Tab, Space) remain usable.
        let plainCharUnsecure = EventInspection(category: .keyDown, sourceUnixPID: 0, keyCode: 0, modifiers: [], isSecureInputActive: false)
        let plainCharKeyUp = EventInspection(category: .keyUp, sourceUnixPID: 0, keyCode: 0, modifiers: [], isSecureInputActive: false)
        let escKey = EventInspection(category: .keyDown, sourceUnixPID: 0, keyCode: 53, modifiers: [], isSecureInputActive: false)
        let returnKey = EventInspection(category: .keyDown, sourceUnixPID: 0, keyCode: 36, modifiers: [], isSecureInputActive: false)
        let tabKey = EventInspection(category: .keyDown, sourceUnixPID: 0, keyCode: 48, modifiers: [], isSecureInputActive: false)
        let spaceKey = EventInspection(category: .keyDown, sourceUnixPID: 0, keyCode: 49, modifiers: [], isSecureInputActive: false)
        XCTAssertEqual(EventDecisionEngine.decide(event: plainCharUnsecure, policy: authPolicy), .block(countAsTamper: false))
        XCTAssertEqual(EventDecisionEngine.decide(event: plainCharKeyUp, policy: authPolicy), .passThrough)
        XCTAssertEqual(EventDecisionEngine.decide(event: escKey, policy: authPolicy), .passThrough)
        XCTAssertEqual(EventDecisionEngine.decide(event: returnKey, policy: authPolicy), .passThrough)
        XCTAssertEqual(EventDecisionEngine.decide(event: tabKey, policy: authPolicy), .passThrough)
        XCTAssertEqual(EventDecisionEngine.decide(event: spaceKey, policy: authPolicy), .passThrough)

        // System / window-switching shortcuts are ALWAYS blocked even under Secure Input
        let blockedEvents: [EventInspection] = [
            EventInspection(category: .keyDown, sourceUnixPID: 0, keyCode: 48, modifiers: [.command], isSecureInputActive: true), // Cmd+Tab
            EventInspection(category: .keyDown, sourceUnixPID: 0, keyCode: 12, modifiers: [.command], isSecureInputActive: true), // Cmd+Q
            EventInspection(category: .keyDown, sourceUnixPID: 0, keyCode: 53, modifiers: [.command, .option], isSecureInputActive: true), // Cmd+Opt+Esc
            EventInspection(category: .keyDown, sourceUnixPID: 0, keyCode: 124, modifiers: [.control], isSecureInputActive: true), // Ctrl+Right
            EventInspection(category: .keyDown, sourceUnixPID: 0, keyCode: 48, modifiers: [.option], isSecureInputActive: true), // Opt+Tab
            EventInspection(category: .keyDown, sourceUnixPID: 0, keyCode: 49, modifiers: [.option], isSecureInputActive: true), // Opt+Space
            EventInspection(category: .keyDown, sourceUnixPID: 0, keyCode: 160, modifiers: [], isSecureInputActive: true), // Mission Control
            EventInspection(category: .keyDown, sourceUnixPID: 0, keyCode: 99, modifiers: [], isSecureInputActive: true),  // F3
            EventInspection(category: .keyDown, sourceUnixPID: 0, keyCode: 177, modifiers: [], isSecureInputActive: true), // Spotlight
            EventInspection(category: .keyDown, sourceUnixPID: 0, keyCode: 103, modifiers: [], isSecureInputActive: true), // F11 Show Desktop
            EventInspection(category: .flagsChanged, sourceUnixPID: 0, keyCode: 63, modifiers: [], isSecureInputActive: true), // Fn/Globe
            EventInspection(category: .gesture, sourceUnixPID: 0),
            EventInspection(category: .systemDefined, sourceUnixPID: 0)
        ]
        for ev in blockedEvents {
            XCTAssertEqual(EventDecisionEngine.decide(event: ev, policy: authPolicy), .block(countAsTamper: false), "Expected block for \(ev)")
        }

        // Pointer bounds enforcement during .authenticating
        let clickInside = EventInspection(category: .mouseClick, sourceUnixPID: 0, isInsideAuthWindow: true)
        let clickOutside = EventInspection(category: .mouseClick, sourceUnixPID: 0, isInsideAuthWindow: false)
        let scrollOutside = EventInspection(category: .scroll, sourceUnixPID: 0, isInsideAuthWindow: false)
        let moveNormal = EventInspection(category: .mouseMove, sourceUnixPID: 0, isInsideAuthWindow: false, isInRestrictedScreenZone: false)
        let moveMenuBar = EventInspection(category: .mouseMove, sourceUnixPID: 0, isInsideAuthWindow: false, isInRestrictedScreenZone: true)

        XCTAssertEqual(EventDecisionEngine.decide(event: clickInside, policy: authPolicy), .passThrough)
        XCTAssertEqual(EventDecisionEngine.decide(event: clickOutside, policy: authPolicy), .block(countAsTamper: false))
        XCTAssertEqual(EventDecisionEngine.decide(event: scrollOutside, policy: authPolicy), .block(countAsTamper: false))
        XCTAssertEqual(EventDecisionEngine.decide(event: moveNormal, policy: authPolicy), .passThrough)
        XCTAssertEqual(EventDecisionEngine.decide(event: moveMenuBar, policy: authPolicy), .block(countAsTamper: false))
    }

    func testExtraBlockedEventTypesIncludeQuickLookAndExcludeMouseCancelled() {
        XCTAssertTrue(EventDecisionEngine.extraBlockedRawEventTypes.contains(33)) // QuickLook
        XCTAssertTrue(EventDecisionEngine.extraBlockedRawEventTypes.contains(34)) // Pressure
        XCTAssertTrue(EventDecisionEngine.extraBlockedRawEventTypes.contains(18)) // Rotate
        XCTAssertFalse(EventDecisionEngine.extraBlockedRawEventTypes.contains(40)) // MouseCancelled must not be blocked
        XCTAssertTrue(EventDecisionEngine.systemAuthWindowOwners.contains("coreautha"))
    }
}
