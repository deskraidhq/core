import Foundation

/// Physical writing presses only: a single printable character (letter, digit,
/// punctuation, symbol or combining mark) with no Command or Control held.
/// Option remains valid for accented letters and alternate-layout punctuation;
/// Command/Control combinations are shortcuts. The helper counts these for its
/// batches; the Scribe's Shelf compares the lifetime total against book lengths.
public nonisolated enum WritingPress {

    /// `KeyLabel.name(for:)` results that are key names, never writing. F-keys
    /// are generated to match the label mapper's `0xF704...0xF726` range.
    private static let nonWriting: Set<String> = {
        var names: Set<String> = [
            "Return", "Tab", "Delete", "Esc", "Del →",
            "←", "→", "↓", "↑", "Home", "End", "Page ↑", "Page ↓"
        ]
        for index in 1...35 { names.insert("F\(index)") }
        return names
    }()

    public static func counts(_ stroke: InputStroke) -> Bool {
        guard stroke.kind == .keyDown, !stroke.isRepeat,
              stroke.modifiers.intersection([.command, .control]).isEmpty,
              let label = stroke.label else { return false }
        if label == "Space" { return true }
        guard !nonWriting.contains(label) else { return false }
        // Classify the uppercased label's scalars: case mapping stays within
        // letters, so membership is unchanged, and length-changing mappings
        // (ß → SS, the Latin ligatures) stay letters.
        return label.unicodeScalars.allSatisfy {
            CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0)
                || CharacterSet.punctuationCharacters.contains($0) || CharacterSet.symbols.contains($0)
                || CharacterSet.nonBaseCharacters.contains($0)
        }
    }
}
