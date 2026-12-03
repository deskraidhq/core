import Foundation

/// Collapses the label of a keystroke, so nothing downstream can read which letter was pressed.
///
/// One function, `anonymise(_:)`, maps a `RawStroke` to the `SentStroke` the game may receive and
/// decides `label` only: kind, modifiers, repeat, synthetic and timestamp are carried through
/// untouched, so every derived flag (`isShortcut`, `isWritingPress`) keeps the meaning #58 gave it,
/// and a consumer can count writing presses on the stroke it got from the tap.
///
/// The contract:
/// * a letter becomes its block's representative for its `LetterGroup`;
/// * digits become `"1"`, printable ASCII that is not a letter becomes `"."`, and any other
///   printable becomes `"altro"` — the game's `.digits` and `.punctuation` conditions still match
///   the strokes they matched before;
/// * Space, Return, Tab, Delete, Esc, the arrows, the navigation keys, the F-keys and the modifier
///   keys pass through untouched: the game reads them by name and none of them is a letter;
/// * a letter held with Command or Control becomes its chord's class — the game's only
///   letter-literal conditions are those chords (⌘Z, ⌃W …), so the letter itself stays behind and
///   the class carries the meaning. Option and Shift do not exempt, so ⌥E and ⇧E stay anonymous.
///
/// One instance per input stream: the block counter is state. A stroke that is not an anonymisable
/// letter (a click, a gesture, a digit, an exempt chord) leaves the block untouched, because a
/// block exists to hold one representative per group and only letters have one.
public nonisolated struct Anonymiser {

    /// Letter strokes per block, a block being the unit one representative mapping covers.
    ///
    /// The length is a free choice — the rule only says the mapping changes when a block
    /// completes — and 64 is short on purpose. The mapping is the only thread tying a
    /// representative back to a letter, and a window of collapsed text is what a solver scores
    /// against English: a few dozen letters of it is comfortable for an n-gram attack, a handful
    /// is not. Shorter costs nothing, because a reshuffle is 11 weighted draws and no game rule
    /// reads a representative as anything but its group. At an ordinary typing speed a block
    /// turns over about every 20 seconds.
    public static let blockLength = 64

    /// The label a digit is shown as.
    public static let digitLabel = MaskedLabel.digit.label
    /// The label printable ASCII punctuation and symbols are shown as.
    public static let punctuationLabel = MaskedLabel.punctuation.label
    /// The label every other printable is shown as — accented letters, currency signs, scripts
    /// outside ASCII. All letters, so `WritingPress` still counts it.
    public static let otherLabel = MaskedLabel.other.label

    /// The labels that name a key rather than a character, exactly as `KeyLabel.name(for:)`
    /// writes them: passed through untouched. `ExemptKey` owns the table and this is the same list
    /// as strings, for callers that match a label.
    public static let exemptLabels: Set<String> = Set(ExemptKey.all.map { $0.label })

    /// English letter frequency in percent (Norvig's counts over the Google Books corpus). A
    /// block's representative for each group is drawn in proportion to these, so the collapsed
    /// text keeps the shape of typed English inside every group instead of looking uniform. The
    /// table is fixed: nothing about the player's typing ever feeds the draw.
    static let englishShares: [Character: Double] = [
        "A": 8.167, "B": 1.492, "C": 2.782, "D": 4.253, "E": 12.702, "F": 2.228,
        "G": 2.015, "H": 6.094, "I": 6.966, "J": 0.153, "K": 0.772, "L": 4.025,
        "M": 2.406, "N": 6.749, "O": 7.507, "P": 1.929, "Q": 0.095, "R": 5.987,
        "S": 6.327, "T": 9.056, "U": 2.758, "V": 0.978, "W": 2.360, "X": 0.150,
        "Y": 1.974, "Z": 0.074
    ]

    /// The block the mapping belongs to; 1 for the block drawn at construction.
    public private(set) var blockNumber = 1
    /// Letters anonymised in the current block, `1...blockLength` after each letter stroke and `0`
    /// before the block's first one.
    public private(set) var lettersInBlock = 0

    private var representatives: [LetterGroup: Character]
    private let random: () -> Double

    /// The live anonymiser: the system RNG, so a block's mapping cannot be predicted outside the
    /// process.
    public init() {
        self.init(random: { Double.random(in: 0..<1) })
    }

    /// The same anonymiser over an injected source of uniform `0..<1` draws, so a run is
    /// reproducible; tests use a seeded generator, production uses `init()`.
    public init(random: @escaping () -> Double) {
        self.random = random
        self.representatives = Anonymiser.draw(using: random)
    }

    /// The letter `group` is shown as during the current block. Every group is drawn at
    /// construction and on every reshuffle, so the mapping is total; the fallback is the group's
    /// first letter, still a member of the group and so still anonymous.
    public func representative(for group: LetterGroup) -> Character {
        representatives[group] ?? group.letters[0]
    }

    /// The one reduction: `raw` with its label decided, as the game may receive it.
    ///
    /// A letter becomes its group's representative for the current block, a key name becomes
    /// itself (`.literal`), a digit, punctuation mark or other printable becomes its fixed mask
    /// (`.masked`), and a letter held with Command or Control becomes its chord's class
    /// (`.shortcut`). A stroke with no label — a click, a gesture, an unnamed key — keeps it empty.
    public mutating func anonymise(_ raw: RawStroke) -> SentStroke {
        guard let label = raw.label else { return SentStroke(raw, label: nil) }

        if raw.kind == .keyDown, let pressed = Self.letter(of: label) {
            guard raw.modifiers.intersection([.command, .control]).isEmpty else {
                return SentStroke(raw, label: .shortcut(ShortcutClass(letter: pressed.letter,
                                                                      modifiers: raw.modifiers)))
            }
            if lettersInBlock >= Anonymiser.blockLength { reshuffle() }
            lettersInBlock += 1
            let shown = representative(for: pressed.group)
            return SentStroke(raw, label: .group(Representative(shown, in: pressed.group)))
        }

        let sent = ExemptKey(label: label).map(SentLabel.literal)
            ?? .masked(Self.maskedLabel(for: label))
        return SentStroke(raw, label: sent)
    }

    /// The same reduction carried back to an `InputStroke`, for the boundary that still takes one:
    /// the stroke with `label` replaced by the string its `SentLabel` reads as. It goes through
    /// `anonymise(_: RawStroke)` so there is one place deciding what is exempt and what is masked,
    /// and so both entry points advance the block counter alike.
    public mutating func anonymise(_ stroke: InputStroke) -> InputStroke {
        var anonymised = stroke
        anonymised.label = anonymise(RawStroke(stroke)).label?.label
        return anonymised
    }

    private mutating func reshuffle() {
        representatives = Anonymiser.draw(using: random)
        blockNumber += 1
        lettersInBlock = 0
    }

    /// The group of the ASCII letter `label` names and the letter itself, or `nil` — a key name, a
    /// digit, punctuation, or a character outside ASCII (including a case mapping longer than one
    /// letter, ß → SS).
    private static func letter(of label: String) -> (group: LetterGroup, letter: Character)? {
        guard label.count == 1, let letter = label.first, letter.unicodeScalars.count == 1,
              letter.isASCII, let group = LetterGroup(letter: letter) else { return nil }
        return (group, letter)
    }

    /// The mask for a label that is neither a letter nor a key name, which the caller has already
    /// ruled out: a single printable ASCII character left here is a digit, punctuation or a
    /// symbol; anything longer or non-ASCII is "other printable".
    private static func maskedLabel(for label: String) -> MaskedLabel {
        let scalars = label.unicodeScalars
        guard scalars.count == 1, let scalar = scalars.first, scalar.isASCII, scalar.value > 0x20 else {
            return .other
        }
        return (0x30...0x39).contains(scalar.value) ? .digit : .punctuation
    }

    /// One weighted draw per group: the block's mapping.
    private static func draw(using random: () -> Double) -> [LetterGroup: Character] {
        var drawn: [LetterGroup: Character] = [:]
        for group in LetterGroup.allCases {
            let letters = group.letters
            var point = random() * letters.reduce(0.0) { $0 + share(of: $1) }
            var chosen = letters[letters.count - 1]
            for letter in letters {
                point -= share(of: letter)
                if point < 0 {
                    chosen = letter
                    break
                }
            }
            drawn[group] = chosen
        }
        return drawn
    }

    /// Every letter of every group has a share; the tests hold the table to that.
    private static func share(of letter: Character) -> Double {
        englishShares[letter] ?? 0
    }
}
