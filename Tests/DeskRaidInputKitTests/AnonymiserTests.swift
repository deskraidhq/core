import XCTest
@testable import DeskRaidInputKit

/// The reduction from a raw keystroke to an anonymous one: the exemption table, one
/// representative per group per block, and the two statistical properties the plan asks for
/// (output uncorrelated with what was typed, per-group counts preserved).
final class AnonymiserTests: XCTestCase {

    // MARK: - Building blocks

    private func key(_ label: String, _ modifiers: InputStroke.Modifiers = [],
                     repeating: Bool = false) -> InputStroke {
        InputStroke(kind: .keyDown, label: label, modifiers: modifiers,
                    isRepeat: repeating, isSynthetic: false, timestamp: 0)
    }

    private func makeAnonymiser(seed: UInt64 = 1) -> Anonymiser {
        let random = SeededRandom(seed: seed)
        return Anonymiser(random: random.next)
    }

    /// The block's mapping, as the game would see it through the labels it receives.
    private func mapping(_ anonymiser: Anonymiser) -> [LetterGroup: Character] {
        Dictionary(uniqueKeysWithValues: LetterGroup.allCases.map {
            ($0, anonymiser.representative(for: $0))
        })
    }

    private func advance(_ anonymiser: inout Anonymiser, letters: Int) {
        for _ in 0..<letters { _ = anonymiser.anonymise(key("E")) }
    }

    // MARK: - The exemption table

    func testNamedKeysPassThroughUnchanged() {
        var anonymiser = makeAnonymiser()
        var labels = ["Space", "Return", "Tab", "Delete", "Esc", "Del →",
                      "←", "→", "↓", "↑", "Home", "End", "Page ↑", "Page ↓"]
        labels += (1...35).map { "F\($0)" }
        for label in labels {
            let stroke = key(label)
            XCTAssertEqual(anonymiser.anonymise(stroke), stroke, "\(label) must pass through")
            XCTAssertEqual(anonymiser.lettersInBlock, 0, "\(label) must not advance the block")
        }
    }

    func testModifierStrokesPassThroughUnchanged() {
        var anonymiser = makeAnonymiser()
        for label in ["Command", "Control", "Option", "Shift", "Fn", "Caps Lock"] {
            let stroke = InputStroke(kind: .flagsChanged, label: label, modifiers: [],
                                     isRepeat: false, isSynthetic: false, timestamp: 0)
            XCTAssertEqual(anonymiser.anonymise(stroke), stroke, label)
        }
    }

    func testCommandAndControlLettersBecomeTheirChordClass() {
        var anonymiser = makeAnonymiser()
        let held: [InputStroke.Modifiers] = [
            .command, .control, [.command, .control], [.command, .shift], [.control, .option]
        ]
        for group in LetterGroup.allCases {
            for letter in group.letters {
                for modifiers in held {
                    let stroke = key(String(letter), modifiers)
                    let anonymised = anonymiser.anonymise(stroke)
                    XCTAssertEqual(anonymised.label,
                                   ShortcutClass(letter: letter, modifiers: modifiers).name,
                                   "\(letter) with \(modifiers)")
                    XCTAssertEqual(anonymised.modifiers, modifiers)
                }
            }
        }
        XCTAssertEqual(anonymiser.lettersInBlock, 0, "a chord must not advance the block")
    }

    func testOptionAndShiftLettersStayAnonymous() {
        var anonymiser = makeAnonymiser()
        let held: [InputStroke.Modifiers] = [.option, .shift, [.option, .shift], .fn]
        for group in LetterGroup.allCases {
            for letter in group.letters {
                for modifiers in held {
                    let anonymised = anonymiser.anonymise(key(String(letter), modifiers))
                    XCTAssertEqual(anonymised.label,
                                   String(anonymiser.representative(for: group)),
                                   "\(letter) with \(modifiers) must be anonymous")
                    XCTAssertEqual(anonymised.modifiers, modifiers)
                }
            }
        }
    }

    func testClicksAndGesturesPassThroughUnchanged() {
        var anonymiser = makeAnonymiser()
        let click = InputStroke(kind: .click(.left), label: nil, modifiers: [],
                                isRepeat: false, isSynthetic: false, timestamp: 1)
        XCTAssertEqual(anonymiser.anonymise(click), click)
        let gesture = InputStroke.gesture(.scroll(phase: 1, momentum: 0), synthetic: false, timestamp: 2)
        XCTAssertEqual(anonymiser.anonymise(gesture), gesture)
    }

    // MARK: - Digits, punctuation and everything else printable

    func testDigitsBecomeOne() {
        var anonymiser = makeAnonymiser()
        for digit in "0123456789" {
            XCTAssertEqual(anonymiser.anonymise(key(String(digit))).label,
                           Anonymiser.digitLabel, String(digit))
        }
    }

    func testPrintableASCIIThatIsNotALetterBecomesAPoint() {
        var anonymiser = makeAnonymiser()
        // Every printable ASCII scalar that is not a letter or a digit, so the game's
        // `.punctuation` condition keeps matching the strokes it matched before.
        let labels = (0x21...0x7E)
            .filter { !(0x30...0x39).contains($0) && !(0x41...0x5A).contains($0) }
            .map { String(UnicodeScalar(UInt8($0))) }
        XCTAssertEqual(labels.count, 58)
        for label in labels {
            XCTAssertEqual(anonymiser.anonymise(key(label)).label,
                           Anonymiser.punctuationLabel, label)
        }
    }

    func testEverythingElsePrintableBecomesOther() {
        var anonymiser = makeAnonymiser()
        // Accented letters, a symbol, non-Latin script, and "SS" — what `KeyLabel` makes of ß,
        // which is why a case mapping longer than one character must not read as two letters.
        for label in ["É", "ü", "ß", "SS", "€", "日本語"] {
            XCTAssertEqual(anonymiser.anonymise(key(label)).label, Anonymiser.otherLabel, label)
        }
    }

    // MARK: - One representative per group per block

    func testEveryRepresentativeIsAMemberOfItsGroup() {
        var anonymiser = makeAnonymiser()
        for block in 0..<3 {
            for group in LetterGroup.allCases {
                XCTAssertTrue(group.letters.contains(anonymiser.representative(for: group)),
                              "block \(block + 1): \(group.letters) drawn as \(anonymiser.representative(for: group))")
            }
            advance(&anonymiser, letters: Anonymiser.blockLength)
        }
    }

    func testAWholeBlockIsShownAsTheSameRepresentative() {
        var anonymiser = makeAnonymiser()
        let drawn = mapping(anonymiser)
        let letters = LetterGroup.allCases.flatMap { $0.letters }
        for position in 1...Anonymiser.blockLength {
            let letter = letters[(position - 1) % letters.count]
            let group = LetterGroup(letter: letter)!
            XCTAssertEqual(anonymiser.anonymise(key(String(letter))).label,
                           String(drawn[group]!))
            XCTAssertEqual(anonymiser.lettersInBlock, position)
            XCTAssertEqual(mapping(anonymiser), drawn, "the mapping moved inside block 1")
        }
        XCTAssertEqual(anonymiser.blockNumber, 1)
    }

    func testReshuffleHappensOnlyWhenABlockCompletes() {
        var anonymiser = makeAnonymiser()
        var drawn: [[LetterGroup: Character]] = [mapping(anonymiser)]
        for _ in 1...(3 * Anonymiser.blockLength) {
            let before = mapping(anonymiser)
            let block = anonymiser.blockNumber
            let letters = anonymiser.lettersInBlock
            _ = anonymiser.anonymise(key("E"))
            if letters == Anonymiser.blockLength {
                // The block was full: this letter opens the next one and the mapping is redrawn.
                XCTAssertEqual(anonymiser.blockNumber, block + 1)
                XCTAssertEqual(anonymiser.lettersInBlock, 1)
                drawn.append(mapping(anonymiser))
            } else {
                XCTAssertEqual(anonymiser.blockNumber, block)
                XCTAssertEqual(anonymiser.lettersInBlock, letters + 1)
                XCTAssertEqual(mapping(anonymiser), before, "the mapping moved inside a block")
            }
        }
        XCTAssertEqual(drawn.count, 3, "one draw at construction plus a redraw at each completed block")
        XCTAssertTrue(zip(drawn, drawn.dropFirst()).contains { $0 != $1 },
                      "a reshuffle must draw again, not replay the previous block")
    }

    func testOnlyAnonymisedLettersAdvanceTheBlock() {
        var anonymiser = makeAnonymiser()
        for label in ["Space", "Return", "0", "7", ",", ".", "$", "F5", "←", "Caps Lock"] {
            _ = anonymiser.anonymise(key(label))
            XCTAssertEqual(anonymiser.lettersInBlock, 0, label)
        }
        _ = anonymiser.anonymise(key("S", .command))
        _ = anonymiser.anonymise(key("S", .control))
        XCTAssertEqual(anonymiser.lettersInBlock, 0)

        for _ in 1...Anonymiser.blockLength { _ = anonymiser.anonymise(key("A")) }
        XCTAssertEqual(anonymiser.lettersInBlock, Anonymiser.blockLength)
        XCTAssertEqual(anonymiser.blockNumber, 1)

        // An option-held letter is anonymous, so it counts like any other letter.
        _ = anonymiser.anonymise(key("A", .option))
        XCTAssertEqual(anonymiser.blockNumber, 2)
        XCTAssertEqual(anonymiser.lettersInBlock, 1)
    }

    // MARK: - Only the label

    func testOnlyTheLabelIsRewritten() {
        var anonymiser = makeAnonymiser()
        let stroke = InputStroke(kind: .keyDown, label: "E", modifiers: [.option],
                                 isRepeat: true, isSynthetic: true, timestamp: 12.5)
        let anonymised = anonymiser.anonymise(stroke)
        XCTAssertEqual(anonymised.label, String(anonymiser.representative(for: .eiou)))
        XCTAssertEqual(anonymised.kind, stroke.kind)
        XCTAssertEqual(anonymised.modifiers, stroke.modifiers)
        XCTAssertTrue(anonymised.isRepeat)
        XCTAssertTrue(anonymised.isSynthetic)
        XCTAssertEqual(anonymised.timestamp, stroke.timestamp)
    }

    // MARK: - #58's derived flags

    func testWritingPressVerdictSurvivesAnonymising() {
        var anonymiser = makeAnonymiser()
        var labels = ["Space", "Return", "Tab", "Delete", "Esc", "Del →",
                      "←", "→", "↓", "↑", "Home", "End", "Page ↑", "Page ↓",
                      "0", "5", ",", ".", "/", "$", "\"", "É", "ü", "ß", "€"]
        labels += (1...35).map { "F\($0)" }
        labels += LetterGroup.allCases.flatMap { $0.letters.map(String.init) }
        for label in labels {
            let stroke = key(label)
            XCTAssertEqual(WritingPress.counts(anonymiser.anonymise(stroke)),
                           WritingPress.counts(stroke), label)
        }
        // Chords and repeats keep their verdicts: the helper counts writing presses on the stroke
        // it got from the tap, and anonymity does not move that line.
        XCTAssertFalse(WritingPress.counts(anonymiser.anonymise(key("A", repeating: true))))
        XCTAssertFalse(WritingPress.counts(anonymiser.anonymise(key("A", .command))))
        XCTAssertFalse(WritingPress.counts(anonymiser.anonymise(key("A", .control))))
        XCTAssertTrue(WritingPress.counts(anonymiser.anonymise(key("A", .option))))
        XCTAssertTrue(WritingPress.counts(anonymiser.anonymise(key("A", .shift))))
        XCTAssertTrue(WritingPress.counts(anonymiser.anonymise(key("É", .option))))
    }

    func testAnOtherPrintableIsCountedAsWriting() {
        // "altro" is letters, so `WritingPress` counts it: an accented letter keeps its count
        // instead of being lost. A label `WritingPress` does not classify at all (a letter
        // number, ①) gains one — the single deliberate widening, because the alternative is
        // losing every non-ASCII press from the total.
        var anonymiser = makeAnonymiser()
        XCTAssertEqual(anonymiser.anonymise(key("①")).label, Anonymiser.otherLabel)
        XCTAssertTrue(WritingPress.counts(anonymiser.anonymise(key("①"))))
    }

    func testShortcutFlagIsNotAffected() {
        var anonymiser = makeAnonymiser()
        let strokes: [(String, InputStroke.Modifiers)] = [
            ("Space", []), ("Return", []), ("F5", []), ("←", []),
            ("A", []), ("A", .shift), ("A", .option), ("A", .command), ("A", .control),
            ("Z", [.command, .shift]), ("E", [.option, .shift])
        ]
        for (label, modifiers) in strokes {
            let stroke = key(label, modifiers)
            XCTAssertEqual(anonymiser.anonymise(stroke).isShortcut, stroke.isShortcut,
                           "\(label) with \(modifiers)")
        }
        // Exemption and #58's shortcut flag answer different questions: ⌥E is anonymised and still
        // a shortcut, ⇧E is anonymised and not one, ⌘E is reduced to its chord class and still one.
        XCTAssertTrue(anonymiser.anonymise(key("E", .option)).isShortcut)
        XCTAssertFalse(anonymiser.anonymise(key("E", .shift)).isShortcut)
        XCTAssertEqual(anonymiser.anonymise(key("E", .command)).label, ShortcutClass.other.name)
        XCTAssertTrue(anonymiser.anonymise(key("E", .command)).isShortcut)
    }

    // MARK: - Statistical

    func testPerGroupCountsSurviveAnonymising() throws {
        let random = SeededRandom(seed: 42)
        var anonymiser = Anonymiser(random: random.next)
        var typed: [LetterGroup: Int] = [:]
        var shown: [LetterGroup: Int] = [:]
        for _ in 0..<20_000 {
            let label = random.letter()
            let group = try XCTUnwrap(LetterGroup(letter: Character(label)))
            typed[group, default: 0] += 1
            let anonymised = try XCTUnwrap(anonymiser.anonymise(key(label)).label)
            let landed = try XCTUnwrap(LetterGroup(letter: Character(anonymised)),
                                       "\(label) was shown as \(anonymised)")
            XCTAssertEqual(landed, group, "\(label) must not leave its group")
            shown[landed, default: 0] += 1
        }
        XCTAssertEqual(typed, shown, "no group may be invented or lost")
    }

    func testTheMappingDoesNotDependOnWhichLetterOfAGroupWasTyped() {
        // Same seed, same block counter: E and I are the same group, so the two streams must
        // produce the same labels. Nothing about the pressed letter reaches the draw.
        var first = Anonymiser(random: SeededRandom(seed: 9).next)
        var second = Anonymiser(random: SeededRandom(seed: 9).next)
        for _ in 0..<(2 * Anonymiser.blockLength) {
            XCTAssertEqual(first.anonymise(key("E")).label, second.anonymise(key("I")).label)
        }
    }

    func testTheMappingDoesNotDependOnTheOrderOfTheLettersTyped() {
        let random = SeededRandom(seed: 21)
        var typed: [String] = []
        for _ in 0..<(3 * Anonymiser.blockLength) { typed.append(random.letter()) }
        let reordered = Array(typed.reversed())

        var first = Anonymiser(random: SeededRandom(seed: 21).next)
        var second = Anonymiser(random: SeededRandom(seed: 21).next)
        var firstMappings: [[LetterGroup: Character]] = []
        var secondMappings: [[LetterGroup: Character]] = []
        for index in typed.indices {
            _ = first.anonymise(key(typed[index]))
            _ = second.anonymise(key(reordered[index]))
            if (index + 1) % Anonymiser.blockLength == 0 {
                firstMappings.append(mapping(first))
                secondMappings.append(mapping(second))
            }
        }
        XCTAssertEqual(firstMappings.count, 3)
        XCTAssertEqual(firstMappings, secondMappings,
                       "the shuffle schedule must follow the block counter, never the keystrokes")
    }

    func testRepresentativesFollowTheDeclaredLetterShares() {
        var anonymiser = makeAnonymiser(seed: 5)
        let blocks = 4_000
        var drawn: [LetterGroup: [Character: Int]] = [:]
        for _ in 0..<blocks {
            for group in LetterGroup.allCases {
                drawn[group, default: [:]][anonymiser.representative(for: group), default: 0] += 1
            }
            advance(&anonymiser, letters: Anonymiser.blockLength)
        }
        for group in LetterGroup.allCases {
            let counts = drawn[group] ?? [:]
            XCTAssertEqual(Set(counts.keys), Set(group.letters),
                           "\(group.letters): every letter of a group must be drawable")
            let total = group.letters.reduce(0.0) { $0 + Anonymiser.englishShares[$1, default: 0] }
            XCTAssertGreaterThan(total, 0)
            for letter in group.letters {
                let expected = Anonymiser.englishShares[letter, default: 0] / total
                let observed = Double(counts[letter] ?? 0) / Double(blocks)
                XCTAssertEqual(observed, expected, accuracy: 0.03,
                               "\(group.letters) shows \(letter) \(observed) of the time")
            }
        }
        // Where a group's shares are clearly apart, the most frequent representative is the
        // group's most frequent letter. SDFHL is 6.33 (S) against 6.09 (H) and QPY 1.97 (Y)
        // against 1.93 (P): a whole 0.01 of the group's draws apart, inside the sampling noise of
        // 4 000 blocks, so those two answer to the share check above and nothing stronger — which
        // is also why one representative is held for a block instead of being drawn per keystroke.
        for group in LetterGroup.allCases {
            let total = group.letters.reduce(0.0) { $0 + Anonymiser.englishShares[$1, default: 0] }
            let shares = group.letters
                .map { ($0, Anonymiser.englishShares[$0, default: 0] / total) }
                .sorted { $0.1 > $1.1 }
            guard shares.count > 1, shares[0].1 - shares[1].1 > 0.1 else { continue }
            let counts = drawn[group] ?? [:]
            XCTAssertEqual(counts.max { $0.value < $1.value }?.key, shares[0].0,
                           "\(group.letters)")
        }
    }
}
