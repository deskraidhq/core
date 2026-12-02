import XCTest
@testable import DeskRaidInputKit

/// Move-only lane: proves the package is importable and its pure pieces behave.
final class InputKitSmokeTests: XCTestCase {
    func testSyntheticInputSourcePID() {
        XCTAssertFalse(SyntheticInput.isSynthetic(sourcePID: 0))
        XCTAssertTrue(SyntheticInput.isSynthetic(sourcePID: 4242))
    }

    func testGestureCounterQuietGap() {
        var counter = GestureCounter()
        XCTAssertTrue(counter.counts(.gesture, at: 0))
        XCTAssertFalse(counter.counts(.gesture, at: 0.1))
        XCTAssertTrue(counter.counts(.gesture, at: 1.0))
    }

    func testInputStrokeFromKeyEvent() {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .shift],
                                     timestamp: 42, windowNumber: 0, context: nil, characters: "a",
                                     charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
        let stroke = InputStroke(event: event)!
        XCTAssertEqual(stroke.kind, .keyDown)
        XCTAssertEqual(stroke.label, "A")
        XCTAssertTrue(stroke.modifiers.contains([.command, .shift]))
        XCTAssertFalse(stroke.isRepeat)
        XCTAssertTrue(stroke.isShortcut)
        XCTAssertFalse(stroke.isWritingPress)
        XCTAssertEqual(stroke.timestamp, 42)
    }

    func testInputStrokeCodableRoundTrip() {
        let stroke = InputStroke.gesture(.scroll(phase: 1, momentum: 0), synthetic: true, timestamp: 9)
        let data = try! JSONEncoder().encode(stroke)
        let decoded = try! JSONDecoder().decode(InputStroke.self, from: data)
        XCTAssertEqual(decoded, stroke)
    }

    func testWritingPressFilters() {
        func key(_ chars: String, _ flags: NSEvent.ModifierFlags = [], repeating: Bool = false) -> InputStroke {
            InputStroke(event: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: 0, windowNumber: 0, context: nil, characters: chars,
                charactersIgnoringModifiers: chars, isARepeat: repeating, keyCode: 1)!)!
        }
        XCTAssertTrue(WritingPress.counts(key("a")))
        XCTAssertTrue(WritingPress.counts(key("ß")))
        XCTAssertTrue(WritingPress.counts(key("1")))
        XCTAssertTrue(WritingPress.counts(key(",")))
        XCTAssertFalse(WritingPress.counts(key("a", .command)))
        XCTAssertFalse(WritingPress.counts(key("a", .control)))
        XCTAssertFalse(WritingPress.counts(key("a", repeating: true)))
    }

    /// The parts initialiser is public for exactly one consumer: a label-less `stroke` event from the helper.
    func testPartsInitialiserCarriesEveryField() {
        let stroke = InputStroke(kind: .keyDown, label: "E", modifiers: [.command], isRepeat: true,
                                 isSynthetic: true, timestamp: 42)
        XCTAssertEqual(stroke.kind, .keyDown)
        XCTAssertEqual(stroke.label, "E")
        XCTAssertEqual(stroke.modifiers, [.command])
        XCTAssertTrue(stroke.isRepeat)
        XCTAssertTrue(stroke.isSynthetic)
        XCTAssertEqual(stroke.timestamp, 42)
    }
}
