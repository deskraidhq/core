import DeskRaidInputKit
import XCTest
@testable import DeskRaidHelperCore

/// The 500-press window: what counts, what a batch carries, and the fact that a partial window is
/// never delivered.
final class KeyCountBatcherTests: XCTestCase {

    private func key(_ label: String, _ modifiers: InputStroke.Modifiers = [],
                     repeating: Bool = false) -> RawStroke {
        RawStroke(kind: .keyDown, label: label, modifiers: modifiers, isRepeat: repeating)
    }

    private func feed(_ batcher: inout KeyCountBatcher, _ label: String, times: Int,
                      _ modifiers: InputStroke.Modifiers = []) -> [KeyCountBatch] {
        (0..<times).compactMap { _ in batcher.record(key(label, modifiers)) }
    }

    func testABatchIsEmittedOnThe500thWritingPressAndNotBefore() {
        var batcher = KeyCountBatcher()
        for _ in 0..<499 {
            XCTAssertNil(batcher.record(key("A")), "the 1st…499th press is a partial sum")
        }
        XCTAssertEqual(batcher.pendingPresses, 499)
        XCTAssertEqual(batcher.pendingLetters, ["A": 499])

        let batch = batcher.record(key("A"))
        XCTAssertEqual(batch?.sequence, 1)
        XCTAssertEqual(batch?.totalPresses, 500)
        XCTAssertEqual(batch?.letters, ["A": 500])
        XCTAssertEqual(batcher.pendingPresses, 0, "nothing of the delivered window stays behind")
        XCTAssertEqual(batcher.pendingLetters, [:])
    }

    func testTheWindowCarriesPerLetterTotalsAndTheTotalPressCount() {
        var batcher = KeyCountBatcher()
        XCTAssertTrue(feed(&batcher, "A", times: 300).isEmpty)
        XCTAssertTrue(feed(&batcher, "B", times: 150).isEmpty)
        XCTAssertTrue(feed(&batcher, "Space", times: 49).isEmpty)

        let batch = batcher.record(key("Space"))
        XCTAssertEqual(batch?.totalPresses, 500)
        XCTAssertEqual(batch?.letters, ["A": 300, "B": 150])
    }

    func testDigitsPunctuationAndSpaceCountInTheTotalButHaveNoLetterRow() {
        var batcher = KeyCountBatcher()
        XCTAssertTrue(feed(&batcher, "1", times: 250).isEmpty)
        XCTAssertTrue(feed(&batcher, ".", times: 249).isEmpty)

        let batch = batcher.record(key("Space"))
        XCTAssertEqual(batch?.totalPresses, 500)
        XCTAssertEqual(batch?.letters, [:], "only the 26 letters have a row")
    }

    func testTheSecondWindowDoesNotCarryTheFirstWindowsLetters() {
        var batcher = KeyCountBatcher()
        XCTAssertEqual(feed(&batcher, "A", times: 500).map(\.sequence), [1])

        XCTAssertTrue(feed(&batcher, "B", times: 250).isEmpty)
        XCTAssertTrue(feed(&batcher, "C", times: 249).isEmpty)
        let second = batcher.record(key("C"))
        XCTAssertEqual(second?.sequence, 2)
        XCTAssertEqual(second?.totalPresses, 500)
        XCTAssertEqual(second?.letters, ["B": 250, "C": 250])
    }

    /// The counter follows the app's own total: every labelled press counts, writing or not, because
    /// `lifetimeKeyPresses` counts Return, Tab, the arrows, the function keys, the modifiers and the
    /// ⌘/⌃ chords too. Only repeats, clicks, gestures and unlabelled strokes are left out.
    func testEveryLabelledPressCounts() {
        var batcher = KeyCountBatcher()
        for label in ["Return", "Tab", "Delete", "Esc", "Del →", "←", "→", "↓", "↑",
                      "Home", "End", "Page ↑", "Page ↓", "F1", "F35"] {
            XCTAssertNotNil(batcher.record(key(label)) ?? KeyCountBatch(sequence: 0, totalPresses: 0, letters: [:]))
        }
        for name in ["Shift", "Command", "Control", "Option", "Fn", "Caps Lock"] {
            batcher = KeyCountBatcher()
            XCTAssertNil(batcher.record(RawStroke(kind: .flagsChanged, label: name)))
            XCTAssertEqual(batcher.pendingPresses, 1, "\(name) is a press the app counts too")
        }

        batcher = KeyCountBatcher()
        for _ in 0..<500 { XCTAssertNil(batcher.record(key("A", repeating: true))) }
        XCTAssertEqual(batcher.pendingPresses, 0, "a held key is one press, and repeats are not presses")

        batcher = KeyCountBatcher()
        for _ in 0..<249 { XCTAssertNil(batcher.record(key("A", .command))) }
        for _ in 0..<249 { XCTAssertNil(batcher.record(key("A", .control))) }
        XCTAssertEqual(batcher.pendingPresses, 498, "a ⌘ or ⌃ chord is still a press the app counts")

        batcher = KeyCountBatcher()
        _ = feed(&batcher, "A", times: 499)
        XCTAssertEqual(batcher.pendingPresses, 499)
        let batch = feed(&batcher, "A", times: 1).first
        XCTAssertEqual(batch?.sequence, 1)
        XCTAssertEqual(batch?.totalPresses, 500)
        XCTAssertEqual(batch?.letters, ["A": 500])
    }

    func testClicksAndGesturesNeverCount() {
        var batcher = KeyCountBatcher()
        for _ in 0..<500 {
            XCTAssertNil(batcher.record(RawStroke(kind: .click(.left), label: nil)))
            XCTAssertNil(batcher.record(RawStroke(kind: .gesture(.discrete), label: nil)))
        }
        XCTAssertEqual(batcher.pendingPresses, 0)
    }

    func testAnOptionHeldLetterIsWritingPress() {
        var batcher = KeyCountBatcher()
        let batch = feed(&batcher, "A", times: 500, .option).first
        XCTAssertEqual(batch?.totalPresses, 500)
        XCTAssertEqual(batch?.letters, ["A": 500])
    }

    func testNonAsciiWritingPressesCountInTheTotalButNotAsALetterRow() {
        var batcher = KeyCountBatcher()
        XCTAssertTrue(feed(&batcher, "É", times: 499).isEmpty)
        let batch = batcher.record(key("É"))
        XCTAssertEqual(batch?.totalPresses, 500)
        XCTAssertEqual(batch?.letters, [:], "`KeyLabel` produces no A–Z row for É")
    }

    func testALetterIsKeyedTheWayKeyLabelWritesIt() {
        // `KeyLabel` uppercases; a caller that hands over a lowercase label still gets the row the
        // game's achievements are keyed by, never a second lowercase row.
        var batcher = KeyCountBatcher()
        XCTAssertEqual(feed(&batcher, "a", times: 500).first?.letters, ["A": 500])
    }

    func testTheSequenceOnlyRisesAndCanBeRestored() {
        var batcher = KeyCountBatcher(startingSequence: 41)
        XCTAssertEqual(feed(&batcher, "A", times: 500).map(\.sequence), [42])
        XCTAssertEqual(feed(&batcher, "A", times: 500).map(\.sequence), [43])
        XCTAssertEqual(batcher.lastSequence, 43)
    }

    func testTheWindowIsExactly500NotAHeartbeat() {
        // A partial sum must not be delivered by time or by any other stroke: only the 500th
        // writing press produces a batch.
        var batcher = KeyCountBatcher()
        for count in 1...499 {
            XCTAssertNil(batcher.record(key("A")), "press \(count)")
        }
        XCTAssertNotNil(batcher.record(key("A")))
        for count in 1...499 {
            XCTAssertNil(batcher.record(key("B")), "press \(count) of the second window")
        }
        XCTAssertNotNil(batcher.record(key("B")))
    }
}
