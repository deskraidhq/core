import XCTest
@testable import DeskRaidInputKit

/// The type half of the privacy boundary: a keystroke reaches the game as one of four labels, and
/// the letter that was pressed is representable in none of them — a ⌘/⌃ chord reaches the game as
/// its class, never the letter.
final class SentStrokeTests: XCTestCase {

    // MARK: - Building blocks

    private func makeAnonymiser(seed: UInt64 = 1) -> Anonymiser {
        Anonymiser(random: SeededRandom(seed: seed).next)
    }

    private func raw(_ label: String, _ modifiers: InputStroke.Modifiers = [],
                     kind: InputStroke.Kind = .keyDown, repeating: Bool = false) -> RawStroke {
        RawStroke(kind: kind, label: label, modifiers: modifiers, isRepeat: repeating)
    }

    /// One keystroke through a fresh anonymiser: block 1's mapping, which a seed fixes.
    private func anonymised(_ label: String, _ modifiers: InputStroke.Modifiers = []) -> SentLabel? {
        var anonymiser = makeAnonymiser()
        return anonymiser.anonymise(raw(label, modifiers)).label
    }

    private func representative(_ label: SentLabel?) -> Representative? {
        guard let label, case .group(let representative) = label else { return nil }
        return representative
    }

    // MARK: - The four cases

    func testEveryLetterArrivesAsItsGroup() {
        var anonymiser = makeAnonymiser()
        for group in LetterGroup.allCases {
            for letter in group.letters {
                guard let shown = representative(anonymiser.anonymise(raw(String(letter))).label) else {
                    return XCTFail("\(letter) did not arrive as a group")
                }
                XCTAssertEqual(shown.group, group, "\(letter) left its group")
                XCTAssertTrue(group.letters.contains(shown.letter),
                              "\(letter) was shown as \(shown.letter), outside \(group.letters)")
            }
        }
    }

    func testEveryExemptKeyArrivesAsItsOwnName() {
        XCTAssertEqual(Set(ExemptKey.all.map { $0.label }), Anonymiser.exemptLabels,
                       "the exempt keys and the anonymiser's label list must be one table")
        XCTAssertEqual(ExemptKey.all.count, 55, "20 named keys and F1…F35")
        var anonymiser = makeAnonymiser()
        for key in ExemptKey.all {
            let stroke = anonymiser.anonymise(raw(key.label))
            XCTAssertEqual(stroke.label, SentLabel.literal(key), key.label)
            XCTAssertEqual(stroke.label?.label, key.label)
            XCTAssertEqual(anonymiser.lettersInBlock, 0, "\(key.label) must not advance the block")
        }
    }

    func testModifierStrokesArriveAsLiterals() {
        var anonymiser = makeAnonymiser()
        let keys: [(String, ExemptKey)] = [
            ("Command", .command), ("Control", .control), ("Option", .option),
            ("Shift", .shift), ("Fn", .fn), ("Caps Lock", .capsLock)
        ]
        for (name, key) in keys {
            let stroke = anonymiser.anonymise(raw(name, kind: .flagsChanged))
            XCTAssertEqual(stroke.kind, .flagsChanged)
            XCTAssertEqual(stroke.label, SentLabel.literal(key), name)
        }
    }

    func testCommandAndControlLettersArriveAsTheirChordClass() {
        var anonymiser = makeAnonymiser()
        let held: [InputStroke.Modifiers] = [.command, .control, [.command, .control],
                                             [.command, .shift], [.control, .option]]
        for group in LetterGroup.allCases {
            for letter in group.letters {
                for modifiers in held {
                    let stroke = anonymiser.anonymise(raw(String(letter), modifiers))
                    let expected = ShortcutClass(letter: letter, modifiers: modifiers)
                    XCTAssertEqual(stroke.label, SentLabel.shortcut(expected),
                                   "\(letter) with \(modifiers)")
                    XCTAssertEqual(stroke.label?.label, expected.name)
                    XCTAssertTrue(stroke.isShortcut)
                    // The invariant the type enforces: a shortcut label always carries the chord.
                    XCTAssertFalse(stroke.modifiers.intersection([.command, .control]).isEmpty)
                }
            }
        }
        XCTAssertEqual(anonymiser.blockNumber, 1, "a chord must not advance the block")
        XCTAssertEqual(anonymiser.lettersInBlock, 0)
    }

    func testOptionAndShiftLettersStayInTheirGroup() {
        var anonymiser = makeAnonymiser()
        let held: [InputStroke.Modifiers] = [.option, .shift, [.option, .shift], .fn]
        for group in LetterGroup.allCases {
            for letter in group.letters {
                for modifiers in held {
                    let stroke = anonymiser.anonymise(raw(String(letter), modifiers))
                    let shown = representative(stroke.label)
                    XCTAssertEqual(shown?.group, group, "\(letter) with \(modifiers)")
                    XCTAssertNotNil(shown, "\(letter) with \(modifiers) passed through")
                }
            }
        }
    }

    func testDigitsArriveMaskedAsOne() {
        for digit in "0123456789" {
            let arrived = anonymised(String(digit))
            XCTAssertEqual(arrived, SentLabel.masked(.digit), String(digit))
            XCTAssertEqual(arrived?.label, "1", String(digit))
            XCTAssertEqual(arrived?.label, Anonymiser.digitLabel)
        }
    }

    func testPrintableASCIIThatIsNotALetterArrivesMaskedAsAPoint() {
        // Every printable ASCII scalar that is not a letter or a digit, so `.punctuation` keeps
        // matching the strokes it matched before.
        let labels = (0x21...0x7E)
            .filter { !(0x30...0x39).contains($0) && !(0x41...0x5A).contains($0) }
            .map { String(UnicodeScalar(UInt8($0))) }
        XCTAssertEqual(labels.count, 58)
        for label in labels {
            let arrived = anonymised(label)
            XCTAssertEqual(arrived, SentLabel.masked(.punctuation), label)
            XCTAssertEqual(arrived?.label, ".", label)
            XCTAssertEqual(arrived?.label, Anonymiser.punctuationLabel)
        }
    }

    func testEverythingElsePrintableArrivesMaskedAsOther() {
        for label in ["É", "ü", "ß", "SS", "€", "日本語", "①"] {
            let arrived = anonymised(label)
            XCTAssertEqual(arrived, SentLabel.masked(.other), label)
            XCTAssertEqual(arrived?.label, "altro", label)
            XCTAssertEqual(arrived?.label, Anonymiser.otherLabel)
        }
    }

    func testTheShortcutCaseIsOnlyForLetters() {
        // The case exists for the chords the game's conditions name; a chord on anything else
        // keeps the case it has on its own, so a shortcut label is never a surprise character.
        XCTAssertEqual(anonymised("Space", .command), SentLabel.literal(.space))
        XCTAssertEqual(anonymised("F5", .command), SentLabel.literal(.function(5)))
        XCTAssertEqual(anonymised("←", .control), SentLabel.literal(.arrowLeft))
        XCTAssertEqual(anonymised("5", .command), SentLabel.masked(.digit))
        XCTAssertEqual(anonymised(",", .control), SentLabel.masked(.punctuation))
        XCTAssertEqual(anonymised("É", .command), SentLabel.masked(.other))
    }

    // MARK: - A representative never leaves its group

    func testRepresentativeRefusesALetterOutsideItsGroup() {
        for group in LetterGroup.allCases {
            for letter in "ABCDEFGHIJKLMNOPQRSTUVWXYZ" {
                let representative = Representative(group: group, letter: letter)
                if group.letters.contains(letter) {
                    XCTAssertEqual(representative?.group, group)
                    XCTAssertEqual(representative?.letter, letter)
                } else {
                    XCTAssertNil(representative, "\(letter) is not one of \(group.letters)")
                }
            }
            XCTAssertNil(Representative(group: group, letter: "1"))
            XCTAssertNil(Representative(group: group, letter: "É"))
            XCTAssertNil(Representative(group: group, letter: "←"))
        }
    }

    func testEveryDrawnRepresentativeIsInsideItsGroup() {
        // Three blocks, so two reshuffles happen and every draw is checked, not just the first.
        var anonymiser = makeAnonymiser(seed: 7)
        let letters = LetterGroup.allCases.flatMap { $0.letters }
        for _ in 0..<3 {
            for _ in 0..<Anonymiser.blockLength {
                for letter in letters {
                    guard let shown = representative(anonymiser.anonymise(raw(String(letter))).label) else {
                        return XCTFail("\(letter) did not arrive as a group")
                    }
                    XCTAssertEqual(shown.group, LetterGroup(letter: letter))
                    XCTAssertTrue(shown.group.letters.contains(shown.letter),
                                  "\(shown.group.letters) drawn as \(shown.letter)")
                }
            }
        }
    }

    // MARK: - What a string consumer reads

    func testSentLabelGivesTheStringsTodaysConsumersExpect() {
        // The same strokes through both entry points: the string a consumer matches on must not
        // move, or `.digits`, `.punctuation` and the Key Stats rows change with it.
        var viaStroke = makeAnonymiser(seed: 11)
        var viaRaw = makeAnonymiser(seed: 11)
        var labels = ["Space", "Return", "Tab", "Delete", "Esc", "Del →",
                      "←", "→", "↓", "↑", "Home", "End", "Page ↑", "Page ↓",
                      "0", "7", ",", ".", "/", "$", "É", "ü", "ß", "①"]
        labels += (1...35).map { "F\($0)" }
        labels += LetterGroup.allCases.flatMap { $0.letters.map(String.init) }
        let held: [InputStroke.Modifiers] = [[], .command, .control, .option, .shift]
        for modifiers in held {
            for label in labels {
                let old = viaStroke.anonymise(InputStroke(kind: .keyDown, label: label,
                                                          modifiers: modifiers, isRepeat: false,
                                                          isSynthetic: false, timestamp: 0))
                let sent = viaRaw.anonymise(raw(label, modifiers))
                XCTAssertEqual(sent.label?.label, old.label, "\(label) with \(modifiers)")
            }
        }
    }

    func testEverythingButTheLabelIsCarriedAcross() {
        var anonymiser = makeAnonymiser()
        let stroke = RawStroke(kind: .keyDown, label: "E", modifiers: [.option],
                               isRepeat: true, isSynthetic: true, timestamp: 12.5)
        let sent = anonymiser.anonymise(stroke)
        XCTAssertEqual(sent.kind, stroke.kind)
        XCTAssertEqual(sent.modifiers, stroke.modifiers)
        XCTAssertTrue(sent.isRepeat)
        XCTAssertTrue(sent.isSynthetic)
        XCTAssertEqual(sent.timestamp, stroke.timestamp)
        XCTAssertTrue(sent.isShortcut, "⌥E is anonymous and still a shortcut")
        XCTAssertEqual(representative(sent.label)?.group, .eiou)
        XCTAssertEqual(representative(sent.label)?.letter, anonymiser.representative(for: .eiou))
    }

    func testClicksAndGesturesCarryNoLabel() {
        var anonymiser = makeAnonymiser()
        let click = RawStroke(InputStroke(kind: .click(.left), label: nil, modifiers: [],
                                          isRepeat: false, isSynthetic: false, timestamp: 1))
        let sentClick = anonymiser.anonymise(click)
        XCTAssertNil(sentClick.label)
        XCTAssertEqual(sentClick, SentStroke(click, label: nil))

        let gesture = RawStroke(InputStroke.gesture(.scroll(phase: 1, momentum: 0),
                                                    synthetic: false, timestamp: 2))
        XCTAssertNil(anonymiser.anonymise(gesture).label)
    }

    // MARK: - The block counter

    func testOnlyAnonymousLettersAdvanceTheBlock() {
        var anonymiser = makeAnonymiser()
        for label in ["Space", "Return", "0", "7", ",", ".", "$", "F5", "←", "Caps Lock"] {
            _ = anonymiser.anonymise(raw(label))
            XCTAssertEqual(anonymiser.lettersInBlock, 0, label)
        }
        for modifiers in [InputStroke.Modifiers.command, .control] {
            _ = anonymiser.anonymise(raw("S", modifiers))
            XCTAssertEqual(anonymiser.lettersInBlock, 0)
        }

        for _ in 1...Anonymiser.blockLength { _ = anonymiser.anonymise(raw("A")) }
        XCTAssertEqual(anonymiser.lettersInBlock, Anonymiser.blockLength)
        XCTAssertEqual(anonymiser.blockNumber, 1)

        // An option-held letter is anonymous, so it counts like any other letter.
        _ = anonymiser.anonymise(raw("A", .option))
        XCTAssertEqual(anonymiser.blockNumber, 2)
        XCTAssertEqual(anonymiser.lettersInBlock, 1)
    }
}
