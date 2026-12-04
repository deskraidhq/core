import DeskRaidInputKit
import XCTest
@testable import DeskRaidHelperCore

/// The one reduction path: a captured stroke in, the protocol's reduced stroke and (every 500th
/// writing press) a batch out. A paused app or a paused helper produces nothing.
final class HelperPipelineTests: XCTestCase {

    private func key(_ label: String, _ modifiers: InputStroke.Modifiers = [],
                     repeating: Bool = false) -> RawStroke {
        RawStroke(kind: .keyDown, label: label, modifiers: modifiers, isRepeat: repeating)
    }

    func testAPlainLetterIsReducedToItsGroup() throws {
        var pipeline = HelperPipeline()
        let output = pipeline.reduce(key("A"), from: "com.apple.Terminal")

        let label = try XCTUnwrap(output.stroke?.label)
        guard case .group(let representative) = label else {
            return XCTFail("a plain letter must arrive as a group, got \(label)")
        }
        XCTAssertEqual(representative.group, .a)
        XCTAssertEqual(label.label.count, 1)
        XCTAssertNil(output.batch)
    }

    func testACommandChordReachesTheGameAsItsClass() throws {
        var pipeline = HelperPipeline()
        let output = pipeline.reduce(key("C", .command), from: "com.apple.Terminal")
        let label = try XCTUnwrap(output.stroke?.label)
        XCTAssertEqual(label, .shortcut(.clipboard))
        XCTAssertTrue(try XCTUnwrap(output.stroke).isShortcut)
    }

    func testAPausedAppProducesNoStrokeAndDoesNotChangeTheMode() {
        let onePassword = "com.1password.1password"
        var pipeline = HelperPipeline()
        XCTAssertEqual(pipeline.mode, .off)

        let output = pipeline.reduce(key("A"), from: onePassword)
        XCTAssertEqual(output, .empty, "a password-manager key must not leave the helper")
        XCTAssertEqual(pipeline.mode, .off, "a paused app pauses delivery, not the mode")

        pipeline.setLetters(true)
        XCTAssertEqual(pipeline.mode, .on)
        XCTAssertEqual(pipeline.reduce(key("A"), from: onePassword), .empty)
        XCTAssertEqual(pipeline.mode, .on)
    }

    func testAPausedAppDoesNotFeedTheBatcher() {
        var pipeline = HelperPipeline(playerPauseList: PauseList(["com.example.secret"]))

        for _ in 0..<499 {
            XCTAssertNil(pipeline.reduce(key("A"), from: "com.example.normal").batch)
        }
        for _ in 0..<2_000 {
            XCTAssertEqual(pipeline.reduce(key("A"), from: "com.example.secret"), .empty)
        }

        let batch = pipeline.reduce(key("A"), from: "com.example.normal").batch
        XCTAssertEqual(batch?.sequence, 1, "only the 500th counted press completes the window")
        XCTAssertEqual(batch?.totalPresses, 500)
        XCTAssertEqual(batch?.letters, ["A": 500])
    }

    func testAPausedHelperProducesNothing() {
        var pipeline = HelperPipeline()
        pipeline.pause()
        XCTAssertEqual(pipeline.mode, .paused)
        XCTAssertEqual(pipeline.reduce(key("A"), from: "com.apple.Terminal"), .empty)
        XCTAssertEqual(pipeline.reduce(key("A", .command), from: "com.apple.Terminal"), .empty)

        pipeline.resume()
        XCTAssertFalse(pipeline.reduce(key("A"), from: "com.apple.Terminal").isEmpty)
    }

    func testAnUnknownSourceIsNotTreatedAsPaused() {
        var pipeline = HelperPipeline(playerPauseList: PauseList(["com.example.secret"]))
        XCTAssertFalse(pipeline.reduce(key("A"), from: nil).isEmpty)
    }

    func testThe500thWritingPressCarriesAStrokeAndABatch() throws {
        var pipeline = HelperPipeline()
        for _ in 0..<499 { XCTAssertNil(pipeline.reduce(key("A"), from: nil).batch) }

        let output = pipeline.reduce(key("A"), from: nil)
        XCTAssertNotNil(output.stroke, "the batch does not replace the stroke")
        let batch = try XCTUnwrap(output.batch)
        XCTAssertEqual(batch.sequence, 1)
        XCTAssertEqual(batch.totalPresses, 500)
        XCTAssertEqual(batch.letters, ["A": 500])
    }

    func testAForcedPausedAppsReplacesThePlayersList() {
        var pipeline = HelperPipeline(playerPauseList: PauseList(["com.example.player"]))
        XCTAssertTrue(pipeline.pausedApps.contains("com.example.player"))

        pipeline.apply(ManagedKeys(pausedApps: ["com.example.forced"]))
        XCTAssertTrue(pipeline.pausedApps.contains("com.example.forced"))
        XCTAssertFalse(pipeline.pausedApps.contains("com.example.player"))
        XCTAssertFalse(pipeline.reduce(key("A"), from: "com.example.player").isEmpty)
        XCTAssertEqual(pipeline.reduce(key("A"), from: "com.example.forced"), .empty)

        pipeline.apply(ManagedKeys(pausedApps: nil))
        XCTAssertTrue(pipeline.pausedApps.contains("com.example.player"),
                      "removing the forced list gives the player's list back")
        XCTAssertFalse(pipeline.pausedApps.contains("com.example.forced"))
    }

    func testAForcedEmptyPausedAppsListRemovesEveryPause() {
        var pipeline = HelperPipeline(playerPauseList: PauseList(["com.example.player"]))
        pipeline.apply(ManagedKeys(pausedApps: []))
        XCTAssertTrue(pipeline.pausedApps.bundleIdentifiers.isEmpty)
        XCTAssertFalse(pipeline.reduce(key("A"), from: "com.example.player").isEmpty)
    }

    func testForcedDisableLettersProducesMdmBlockedAndRefusesAToggle() {
        var pipeline = HelperPipeline(playerPauseList: .standard)
        pipeline.apply(ManagedKeys(disableLetters: true))
        XCTAssertEqual(pipeline.mode, .mdmBlocked)

        let change = pipeline.setLetters(true)
        XCTAssertTrue(change.refused)
        XCTAssertFalse(change.consentRequired)
        XCTAssertEqual(pipeline.mode, .mdmBlocked)

        pipeline.apply(ManagedKeys(disableLetters: false))
        XCTAssertEqual(pipeline.mode, .off)
        XCTAssertTrue(pipeline.setLetters(true).consentRequired)
    }

    func testInitialForcedDisableLettersIsAppliedOnConstruction() {
        var pipeline = HelperPipeline(managedKeys: ManagedKeys(disableLetters: true))
        XCTAssertEqual(pipeline.mode, .mdmBlocked)
        XCTAssertTrue(pipeline.setLetters(true).refused)
    }

    func testManagedBlockSuppressesStrokesAndDoesNotFeedCounts() {
        var pipeline = HelperPipeline()
        for _ in 0..<499 { XCTAssertNil(pipeline.reduce(key("E"), from: nil).batch) }
        pipeline.apply(ManagedKeys(disableLetters: true))
        for _ in 0..<1_000 {
            for label in ["A", "E", "Space", "Return"] {
                XCTAssertEqual(pipeline.reduce(key(label), from: nil), .empty)
            }
            XCTAssertEqual(pipeline.reduce(key("Z", .command), from: nil), .empty)
            XCTAssertEqual(pipeline.reduce(RawStroke(kind: .click(.left), label: nil), from: nil), .empty)
        }
        pipeline.apply(ManagedKeys())
        let output = pipeline.reduce(key("E"), from: nil)
        XCTAssertNotNil(output.stroke)
        XCTAssertEqual(output.batch?.letters, ["E": 500],
                       "blocked input must never appear in a later batch")
    }

    func testTheDefaultListPausesPasswordManagersAndVpns() {
        let pipeline = HelperPipeline()
        for identifier in ["com.1password.1password", "net.mullvad.vpn"] {
            XCTAssertTrue(pipeline.pausedApps.contains(identifier), identifier)
        }
        XCTAssertFalse(pipeline.pausedApps.contains("com.apple.Terminal"))
    }

    func testTheSameReductionRunsWhenTheLettersAreOnOrOff() throws {
        // The helper always sends `SentStroke`; the mode is what the app may do with it, not a
        // second payload path. This is the boundary the next chunk must not widen.
        let draws: () -> Double = { 0.42 }
        var off = HelperPipeline(anonymiser: Anonymiser(random: draws))
        var on = HelperPipeline(anonymiser: Anonymiser(random: draws))
        on.setLetters(true)

        let offStroke = try XCTUnwrap(off.reduce(key("E"), from: nil).stroke)
        let onStroke = try XCTUnwrap(on.reduce(key("E"), from: nil).stroke)
        XCTAssertEqual(offStroke, onStroke)
    }
}
