import XCTest
@testable import DeskRaidInputKit

/// The 11 groups and the two invariants that make them safe for the game's letter conditions:
/// every group is single-row and single-vowel-class.
final class LetterGroupTests: XCTestCase {

    func testTheElevenGroupsCoverTheTwentySixLettersOnce() {
        XCTAssertEqual(LetterGroup.allCases.count, 11)
        let placed = LetterGroup.allCases.flatMap { $0.letters }
        XCTAssertEqual(placed.count, 26)
        XCTAssertEqual(placed.sorted(), Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ"))
    }

    /// The table from the privacy plan, spelled out: an edit to either side has to agree with this.
    func testTheGroupTableMatchesThePlan() {
        let expected: [(letters: String, row: KeyboardRow, vowelClass: VowelClass)] = [
            ("EIO", .top, .vowel), ("U", .top, .vowel), ("T", .top, .consonant),
            ("QPY", .top, .consonant), ("WR", .top, .consonant),
            ("A", .home, .vowel), ("SDFHL", .home, .consonant), ("GJK", .home, .consonant),
            ("N", .bottom, .consonant), ("ZXVB", .bottom, .consonant), ("CM", .bottom, .consonant)
        ]
        XCTAssertEqual(LetterGroup.allCases.count, expected.count)
        for (group, row) in zip(LetterGroup.allCases, expected) {
            let name = String(group.letters)
            XCTAssertEqual(name, row.letters)
            XCTAssertEqual(group.row, row.row, "\(name) is not on one row")
            XCTAssertEqual(group.vowelClass, row.vowelClass, "\(name) mixes vowels and consonants")
        }
    }

    func testEveryGroupIsSingleRow() {
        for group in LetterGroup.allCases {
            let name = String(group.letters)
            guard let row = group.row else { return XCTFail("\(name) mixes keyboard rows") }
            for letter in group.letters {
                XCTAssertEqual(KeyboardRow(letter: letter), row, "\(letter) of \(name)")
            }
        }
    }

    func testEveryGroupIsSingleVowelClass() {
        for group in LetterGroup.allCases {
            let name = String(group.letters)
            guard let vowelClass = group.vowelClass else {
                return XCTFail("\(name) mixes vowels and consonants")
            }
            for letter in group.letters {
                XCTAssertEqual(vowelClass == .vowel, "AEIOU".contains(letter), "\(letter) of \(name)")
            }
        }
    }

    func testTheRowGroupsRebuildTheKeyboardRows() {
        let typed = "QWERTYUIOPASDFGHJKLZXCVBNM"
        for row in [KeyboardRow.top, .home, .bottom] {
            let grouped = Set(LetterGroup.allCases.filter { $0.row == row }.flatMap { $0.letters })
            let ungrouped = Set(typed.filter { KeyboardRow(letter: $0) == row })
            XCTAssertEqual(grouped, ungrouped, "\(row) is split across groups")
        }
    }

    func testTheVowelGroupsAreExactlyTheVowels() {
        let vowels = Set(LetterGroup.allCases.filter { $0.vowelClass == .vowel }.flatMap { $0.letters })
        XCTAssertEqual(vowels, ["A", "E", "I", "O", "U"])
    }

    func testLetterLookupAcceptsOnlyUppercaseASCIILetters() {
        for letter in "ABCDEFGHIJKLMNOPQRSTUVWXYZ" {
            guard let group = LetterGroup(letter: letter) else {
                return XCTFail("\(letter) is not in any group")
            }
            XCTAssertTrue(group.letters.contains(letter), "\(letter) is in \(group.letters)")
        }
        // `KeyLabel` uppercases, so a lowercase label is never seen; anything that is not an
        // ASCII letter belongs to no group and takes the fixed-label path instead.
        for label: Character in ["a", "1", "É", " ", "ß", "⌘"] {
            XCTAssertNil(LetterGroup(letter: label), "\(label)")
        }
    }
}
