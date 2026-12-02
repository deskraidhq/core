import AppKit
import Foundation
import XCTest
@testable import DeskRaidInputKit

/// The second half of the privacy boundary: when the letters cannot travel as strokes, the helper
/// delivers per-letter totals on their own (DeskRaid #62). Helper and game are separate processes,
/// so the encoded field names are a wire contract and are pinned here.
final class KeyCountBatchTests: XCTestCase {

    private let batch = KeyCountBatch(sequence: 7, totalPresses: 500, letters: ["A": 300, "Q": 200])

    func testRoundTripsThroughJSON() throws {
        let data = try JSONEncoder().encode(batch)
        XCTAssertEqual(try JSONDecoder().decode(KeyCountBatch.self, from: data), batch)
    }

    func testEncodesTheFieldNamesTheGameDecodes() throws {
        let encoded = try JSONEncoder().encode(batch)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(Set(fields.keys), ["sequence", "totalPresses", "letters"])
        XCTAssertEqual(fields["sequence"] as? UInt64, 7)
        XCTAssertEqual(fields["totalPresses"] as? Int, 500)
        XCTAssertEqual(fields["letters"] as? [String: Int], ["A": 300, "Q": 200])
    }

    func testLettersAreTheUppercaseLabelsKeyLabelProduces() throws {
        // Letters keyed any other way would grow a row the game has no achievement for.
        for scalar in UnicodeScalar("A").value...UnicodeScalar("Z").value {
            let letter = String(UnicodeScalar(scalar)!)
            let event = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                characters: letter.lowercased(), charactersIgnoringModifiers: letter.lowercased(),
                isARepeat: false, keyCode: 0))
            XCTAssertEqual(KeyLabel.name(for: event), letter)
        }
    }
}
