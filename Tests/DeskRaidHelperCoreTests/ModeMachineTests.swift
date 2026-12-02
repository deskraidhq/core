import XCTest
@testable import DeskRaidHelperCore

/// The four-state machine: a managed block wins, consent is raised once per genuine off → on, and
/// a whole-helper pause never changes what the player asked for.
final class ModeMachineTests: XCTestCase {

    func testStartsOffAndDoesNotAskOnLaunch() throws {
        let machine = ModeMachine()
        XCTAssertEqual(machine.mode, .off)
        XCTAssertFalse(machine.lettersRequested)
        XCTAssertFalse(machine.isPaused)
        XCTAssertFalse(machine.isManagedBlocked)
        XCTAssertEqual(Set(HelperMode.allCases.map(\.rawValue)),
                       ["off", "on", "paused", "mdmBlocked"], "there is no fifth state")
    }

    func testAGenuineOffToOnAsksForConsentExactlyOnce() {
        var machine = ModeMachine()

        let first = machine.setLetters(true)
        XCTAssertEqual(first.mode, .on)
        XCTAssertTrue(first.consentRequired)
        XCTAssertFalse(first.refused)
        XCTAssertEqual(machine.mode, .on)

        let again = machine.setLetters(true)
        XCTAssertEqual(again.mode, .on)
        XCTAssertFalse(again.consentRequired, "an already-on switch asks nothing")

        let off = machine.setLetters(false)
        XCTAssertEqual(off.mode, .off)
        XCTAssertFalse(off.consentRequired)

        let onAgain = machine.setLetters(true)
        XCTAssertTrue(onAgain.consentRequired, "a second genuine off → on asks again")
    }

    func testTurningOffWhenAlreadyOffIsANoOp() {
        var machine = ModeMachine()
        let change = machine.setLetters(false)
        XCTAssertEqual(change.mode, .off)
        XCTAssertFalse(change.consentRequired)
        XCTAssertFalse(change.refused)
    }

    func testManagedBlockRefusesTheToggleAndKeepsLettersOff() {
        var machine = ModeMachine(isManagedBlocked: true)
        XCTAssertEqual(machine.mode, .mdmBlocked)

        let refused = machine.setLetters(true)
        XCTAssertEqual(refused.mode, .mdmBlocked)
        XCTAssertTrue(refused.refused)
        XCTAssertFalse(refused.consentRequired, "a blocked helper never asks")
        XCTAssertFalse(machine.lettersRequested, "the refused request changed nothing")

        let refusedAgain = machine.setLetters(true)
        XCTAssertTrue(refusedAgain.refused)
        XCTAssertFalse(refusedAgain.consentRequired)
    }

    func testUnblockingRestoresThePlayersSettingWithoutAskingAgain() {
        var machine = ModeMachine()
        machine.setLetters(true)                     // consent was raised here
        machine.setManagedBlock(true)
        XCTAssertEqual(machine.mode, .mdmBlocked)

        let refused = machine.setLetters(true)
        XCTAssertTrue(refused.refused)
        XCTAssertFalse(refused.consentRequired)

        let unblocked = machine.setManagedBlock(false)
        XCTAssertEqual(unblocked.mode, .on, "the player's on came back")
        XCTAssertFalse(unblocked.consentRequired, "the block ending is not a new off → on")
    }

    func testUnblockingAnOffPlayerStaysOff() {
        var machine = ModeMachine()
        machine.setManagedBlock(true)
        let unblocked = machine.setManagedBlock(false)
        XCTAssertEqual(unblocked.mode, .off)
        XCTAssertFalse(unblocked.consentRequired)
    }

    func testAnInitialOnIsARestoreAndNeverAsks() {
        var machine = ModeMachine(lettersRequested: true)
        XCTAssertEqual(machine.mode, .on)

        let request = machine.setLetters(true)
        XCTAssertEqual(request.mode, .on)
        XCTAssertFalse(request.consentRequired, "launch, restore and the migration exception ask nothing")
    }

    func testPauseStopsDeliveryButDoesNotChangeTheLetterSetting() {
        var machine = ModeMachine(lettersRequested: true)

        let paused = machine.pause()
        XCTAssertEqual(paused.mode, .paused)
        XCTAssertFalse(HelperMode.paused.acceptsEvents)
        XCTAssertTrue(machine.lettersRequested)

        let stillOn = machine.setLetters(true)
        XCTAssertEqual(stillOn.mode, .paused)
        XCTAssertFalse(stillOn.consentRequired)

        let resumed = machine.resume()
        XCTAssertEqual(resumed.mode, .on)
        XCTAssertFalse(resumed.consentRequired)
        XCTAssertTrue(machine.lettersRequested)
    }

    func testTurningTheSwitchOnWhilePausedAsksNowAndResumeDoesNotAskAgain() {
        var machine = ModeMachine()
        machine.pause()
        XCTAssertEqual(machine.mode, .paused)

        let change = machine.setLetters(true)
        XCTAssertTrue(change.consentRequired, "the letter setting really went off → on")
        XCTAssertEqual(change.mode, .paused, "but delivery stays paused until resume")

        let resumed = machine.resume()
        XCTAssertEqual(resumed.mode, .on)
        XCTAssertFalse(resumed.consentRequired)
    }

    func testTurningOffWhilePausedLeavesOffAfterResume() {
        var machine = ModeMachine(lettersRequested: true)
        machine.pause()
        machine.setLetters(false)
        XCTAssertEqual(machine.mode, .paused)
        XCTAssertFalse(machine.lettersRequested)
        XCTAssertEqual(machine.resume().mode, .off)
    }

    func testManagedBlockWinsOverPauseAndToggle() {
        var machine = ModeMachine(lettersRequested: true)
        machine.pause()
        XCTAssertEqual(machine.mode, .paused)

        let blocked = machine.setManagedBlock(true)
        XCTAssertEqual(blocked.mode, .mdmBlocked)
        XCTAssertTrue(machine.setLetters(true).refused)
        XCTAssertTrue(machine.pause().refused)
        XCTAssertTrue(machine.resume().refused)
        XCTAssertEqual(machine.mode, .mdmBlocked)

        let unblocked = machine.setManagedBlock(false)
        XCTAssertEqual(unblocked.mode, .paused, "the pause that was accepted before the block returns")
    }

    func testTheManagedBlockIsTheOnlyWayToMdmBlocked() {
        var machine = ModeMachine()
        XCTAssertNotEqual(machine.setLetters(true).mode, .mdmBlocked)
        XCTAssertNotEqual(machine.setLetters(false).mode, .mdmBlocked)
        XCTAssertNotEqual(machine.pause().mode, .mdmBlocked)
        XCTAssertNotEqual(machine.resume().mode, .mdmBlocked)
        XCTAssertEqual(machine.setManagedBlock(true).mode, .mdmBlocked)
    }
}
