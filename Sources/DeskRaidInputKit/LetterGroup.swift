import Foundation

/// The row of the QWERTY layout a letter sits on — the rows `KeyLabel` reads and the game's
/// row conditions (`homeRow`, `topRow`, `bottomRow`) are written against.
public nonisolated enum KeyboardRow: String, Sendable {
    case top, home, bottom
}

extension KeyboardRow {
    /// The row `letter` sits on, or `nil` for anything that is not a letter.
    public nonisolated init?(letter: Character) {
        switch letter {
        case "Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P": self = .top
        case "A", "S", "D", "F", "G", "H", "J", "K", "L": self = .home
        case "Z", "X", "C", "V", "B", "N", "M": self = .bottom
        default: return nil
        }
    }
}

/// Whether a letter is a vowel or a consonant — the split the game's `vowels`/`consonants`
/// conditions are written against.
public nonisolated enum VowelClass: String, Sendable {
    case vowel, consonant
}

/// One of the 11 groups the anonymiser collapses the 26 letters into:
/// `EIO` `U` `T` `QPY` `WR` · `A` `SDFHL` `GJK` · `N` `ZXVB` `CM`.
///
/// The grouping is chosen so that every letter condition the game has survives anonymity: each
/// group lies wholly on one `KeyboardRow` and spells one `VowelClass`, so both `row` and
/// `vowelClass` are single values for every group. A group representative therefore cannot flip a
/// row condition, a vowel/consonant condition, or a literal set that covers whole groups — which
/// is why no item, foe or hero rule changes when letters arrive anonymous.
public nonisolated enum LetterGroup: CaseIterable, Hashable, Sendable {
    case eio, u, t, qpy, wr
    case a, sdfhl, gjk
    case n, zxvb, cm

    /// The letters of the group, in keyboard order.
    public var letters: [Character] {
        switch self {
        case .eio:   return ["E", "I", "O"]
        case .u:     return ["U"]
        case .t:     return ["T"]
        case .qpy:   return ["Q", "P", "Y"]
        case .wr:    return ["W", "R"]
        case .a:     return ["A"]
        case .sdfhl: return ["S", "D", "F", "H", "L"]
        case .gjk:   return ["G", "J", "K"]
        case .n:     return ["N"]
        case .zxvb:  return ["Z", "X", "V", "B"]
        case .cm:    return ["C", "M"]
        }
    }

    /// The group holding `letter`, an uppercase ASCII letter as `KeyLabel` produces it; `nil` for
    /// anything else, so a caller never has to guess what to do with a key name or a digit.
    public init?(letter: Character) {
        switch letter {
        case "E", "I", "O": self = .eio
        case "U":           self = .u
        case "T":           self = .t
        case "Q", "P", "Y": self = .qpy
        case "W", "R":      self = .wr
        case "A":           self = .a
        case "S", "D", "F", "H", "L": self = .sdfhl
        case "G", "J", "K": self = .gjk
        case "N":           self = .n
        case "Z", "X", "V", "B": self = .zxvb
        case "C", "M":      self = .cm
        default: return nil
        }
    }

    private static let vowels: Set<Character> = ["A", "E", "I", "O", "U"]

    /// The one row every letter of the group sits on; `nil` for a group that mixes rows, which
    /// would let a representative flip a row condition. The groups are held to the invariant by
    /// the tests, not by this property.
    public var row: KeyboardRow? {
        let rows = letters.compactMap(KeyboardRow.init(letter:))
        guard rows.count == letters.count, let first = rows.first else { return nil }
        return rows.allSatisfy { $0 == first } ? first : nil
    }

    /// `.vowel` when every letter of the group is A, E, I, O or U, `.consonant` when none is, and
    /// `nil` for a group that mixes the two.
    public var vowelClass: VowelClass? {
        let classes = letters.map { LetterGroup.vowels.contains($0) ? VowelClass.vowel : .consonant }
        guard let first = classes.first else { return nil }
        return classes.allSatisfy { $0 == first } ? first : nil
    }
}
