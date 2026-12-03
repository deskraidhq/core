import Foundation

/// One input event as the game receives it: the label is a closed set, so the letter that was
/// pressed cannot be read back out of the type.
///
/// `Anonymiser.anonymise(_:)` turns a `RawStroke` into this. A consumer that still matches on the
/// label string reads `SentLabel.label`.
public nonisolated struct SentStroke: Equatable, Sendable {

    public let kind: InputStroke.Kind
    /// `nil` when the stroke carries no label at all: clicks, gestures, and keys `KeyLabel` does
    /// not name.
    public let label: SentLabel?
    public let modifiers: InputStroke.Modifiers
    /// `NSEvent.isARepeat` for key strokes; always `false` for clicks and gestures.
    public let isRepeat: Bool
    /// `SyntheticInput.isSynthetic(_:)` for keys and clicks; the source PID for gestures.
    public let isSynthetic: Bool
    /// Seconds since system boot (`NSEvent.timestamp`).
    public let timestamp: TimeInterval

    /// A key held with Command, Control or Option, exactly as `InputStroke.isShortcut` reads it:
    /// the same definition, so moving the boundary onto this type changes no attack rule.
    public var isShortcut: Bool {
        kind == .keyDown && !modifiers.intersection([.command, .control, .option]).isEmpty
    }

    public init(kind: InputStroke.Kind,
                label: SentLabel?,
                modifiers: InputStroke.Modifiers = [],
                isRepeat: Bool = false,
                isSynthetic: Bool = false,
                timestamp: TimeInterval = 0) {
        // A shortcut label is a chord, and a chord is Command or Control held: the class is not
        // enough to re-derive the chord, so the modifier must still be there.
        if case .shortcut = label {
            precondition(!modifiers.intersection([.command, .control]).isEmpty,
                         "a .shortcut label needs Command or Control held: that chord is the only path a shortcut class reaches the game on")
        }
        self.kind = kind
        self.label = label
        self.modifiers = modifiers
        self.isRepeat = isRepeat
        self.isSynthetic = isSynthetic
        self.timestamp = timestamp
    }

    /// The event `raw` carries, with the label the anonymiser decided: every other field is
    /// carried across untouched, which is what keeps `isShortcut` and a write's timing intact.
    public init(_ raw: RawStroke, label: SentLabel?) {
        self.init(kind: raw.kind,
                  label: label,
                  modifiers: raw.modifiers,
                  isRepeat: raw.isRepeat,
                  isSynthetic: raw.isSynthetic,
                  timestamp: raw.timestamp)
    }
}

/// The coarse class of a ⌘/⌃ chord, in place of the letter that was held. `Anonymiser.anonymise`
/// reduces a letter held with Command or Control to one of these, so the game reads `.undo`,
/// `.close`, `.clipboard`, `.find` or `.other` and the letter itself never leaves the helper.
///
/// The mapping is the game's chord conditions written once (`Docs/InputPrivacy.md`): `⌘Z` is the
/// one undo, `⌘W` the one close, `⌘C`/`⌘X`/`⌘V` the clipboard, `⌘F`/`⌘G`/`⌃F` find, and every
/// other ⌘/⌃ letter `other`. A class that names a chord rather than a letter is what lets those
/// conditions survive anonymity without the letter.
public nonisolated enum ShortcutClass: String, Equatable, Sendable {

    /// `⌘Z` — undo.
    case undo
    /// `⌘W` — close the window.
    case close
    /// `⌘C`, `⌘X`, `⌘V` — cut, copy and paste.
    case clipboard
    /// `⌘F`, `⌘G`, `⌃F` — find.
    case find
    /// Any other letter held with ⌘ or ⌃.
    case other

    /// The class the chord of `letter` with `modifiers` spells. This is the one place a chord
    /// letter is read; it returns a class, so the letter stays inside the anonymiser.
    public init(letter: Character, modifiers: InputStroke.Modifiers) {
        let command = modifiers.contains(.command)
        if command {
            switch letter {
            case "Z": self = .undo
            case "W": self = .close
            case "C", "X", "V": self = .clipboard
            case "F", "G": self = .find
            default: self = .other
            }
        } else if letter == "F", modifiers.contains(.control) {
            self = .find
        } else {
            self = .other
        }
    }

    /// The name on the wire and in `SentLabel.label`.
    public var name: String { rawValue }
}

/// The label a `SentStroke` may carry. Four cases, one per way a key can reach the game, so there
/// is no case that holds a pressed letter: a letter is a `group`, a key name a `literal`, a ⌘/⌃
/// chord its `ShortcutClass`, and a replaced character a `masked` label.
public nonisolated enum SentLabel: Equatable, Sendable {

    /// A letter, shown as its `LetterGroup`'s representative for the current block: which letter
    /// of the group was pressed is gone.
    case group(Representative)

    /// A key the game reads by name, passed through untouched and faithful to what was pressed.
    case literal(ExemptKey)

    /// A letter held with Command or Control, reduced to the class of chord it spells — never the
    /// letter. The game reads `.undo`, `.close`, `.clipboard`, `.find` and `.other`, which is
    /// every letter-literal condition it has, expressed without the letter.
    case shortcut(ShortcutClass)

    /// A character that was pressed and replaced by a fixed label. Its opposite: the value is not
    /// what was pressed, and the type says so.
    case masked(MaskedLabel)

    /// The label as a string, for consumers that match on it — `KeyCondition.digits`,
    /// `.punctuation`, the Key Stats rows — and for display.
    public var label: String {
        switch self {
        case .group(let representative): return String(representative.letter)
        case .literal(let key): return key.label
        case .shortcut(let chord): return chord.name
        case .masked(let masked): return masked.label
        }
    }
}

/// A `LetterGroup` shown as one of its own letters, held for one block of typing.
public nonisolated struct Representative: Equatable, Sendable {

    public let group: LetterGroup
    /// One of `group.letters`.
    public let letter: Character

    /// Only a member of `group` can be its representative: every other letter is refused, so the
    /// type cannot be talked into showing a letter outside its own group.
    public init?(group: LetterGroup, letter: Character) {
        guard group.letters.contains(letter) else { return nil }
        self.init(letter, in: group)
    }

    /// A letter the caller already knows is one of `group`'s — the draw iterates `group.letters`,
    /// so it cannot hand out anything else.
    init(_ letter: Character, in group: LetterGroup) {
        self.group = group
        self.letter = letter
    }
}

/// A key the game reads by name and receives as it was pressed: none of these is a letter, and
/// each has exactly one name, so passing it through reveals nothing about what was typed.
public nonisolated enum ExemptKey: Equatable, Sendable {

    case space, returnKey, tab, delete, forwardDelete, escape
    case arrowLeft, arrowRight, arrowDown, arrowUp
    case home, end, pageUp, pageDown
    case capsLock, fn, control, option, command, shift
    /// `F1`…`F35`, the range `KeyLabel` produces.
    case function(Int)

    /// The name `KeyLabel.name(for:)` writes for the key.
    public var label: String {
        switch self {
        case .space: return "Space"
        case .returnKey: return "Return"
        case .tab: return "Tab"
        case .delete: return "Delete"
        case .forwardDelete: return "Del →"
        case .escape: return "Esc"
        case .arrowLeft: return "←"
        case .arrowRight: return "→"
        case .arrowDown: return "↓"
        case .arrowUp: return "↑"
        case .home: return "Home"
        case .end: return "End"
        case .pageUp: return "Page ↑"
        case .pageDown: return "Page ↓"
        case .capsLock: return "Caps Lock"
        case .fn: return "Fn"
        case .control: return "Control"
        case .option: return "Option"
        case .command: return "Command"
        case .shift: return "Shift"
        case .function(let number): return "F\(number)"
        }
    }

    /// The key `label` names, or `nil` for anything else — a letter, a digit, punctuation, a
    /// symbol. This is the table `Anonymiser.exemptLabels` is written from.
    public init?(label: String) {
        switch label {
        case "Space": self = .space
        case "Return": self = .returnKey
        case "Tab": self = .tab
        case "Delete": self = .delete
        case "Del →": self = .forwardDelete
        case "Esc": self = .escape
        case "←": self = .arrowLeft
        case "→": self = .arrowRight
        case "↓": self = .arrowDown
        case "↑": self = .arrowUp
        case "Home": self = .home
        case "End": self = .end
        case "Page ↑": self = .pageUp
        case "Page ↓": self = .pageDown
        case "Caps Lock": self = .capsLock
        case "Fn": self = .fn
        case "Control": self = .control
        case "Option": self = .option
        case "Command": self = .command
        case "Shift": self = .shift
        default:
            guard label.count > 1, label.first == "F", let number = Int(label.dropFirst()),
                  (1...35).contains(number) else { return nil }
            self = .function(number)
        }
    }

    /// Every exempt key, so a test can hold the table to the labels `KeyLabel` writes.
    public static let all: [ExemptKey] = [
        .space, .returnKey, .tab, .delete, .forwardDelete, .escape,
        .arrowLeft, .arrowRight, .arrowDown, .arrowUp,
        .home, .end, .pageUp, .pageDown,
        .capsLock, .fn, .control, .option, .command, .shift
    ] + (1...35).map(ExemptKey.function)
}

/// A character that was pressed and is replaced by a fixed label, so the game still sees the class
/// of key it saw before without seeing the character.
public nonisolated enum MaskedLabel: Equatable, Sendable {

    case digit
    case punctuation
    case other

    /// What the game receives in place of the character that was pressed. These strings are what
    /// `KeyCondition.digits`, `.punctuation` and `WritingPress` match on, so they are fixed:
    /// `Anonymiser.digitLabel`, `.punctuationLabel` and `.otherLabel` read them from here.
    public var label: String {
        switch self {
        case .digit: return "1"
        case .punctuation: return "."
        case .other: return "altro"
        }
    }
}
