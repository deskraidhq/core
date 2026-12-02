import Foundation

/// One input event as the tap saw it, label included: which letter was pressed is still readable
/// here.
///
/// This is the helper's side of the boundary. `SentStroke` is what the game may receive, and
/// `Anonymiser.anonymise(_:)` is the only way from one to the other, so a pressed letter lives in
/// this type and nowhere else on the way in. The stored fields are `InputStroke`'s, unchanged, so
/// the two carry the same event and only the label's type differs.
public nonisolated struct RawStroke: Equatable, Sendable {

    public var kind: InputStroke.Kind
    /// `KeyLabel.name(for:)` verbatim — a letter, a digit, punctuation, a symbol, or a key name.
    public var label: String?
    public var modifiers: InputStroke.Modifiers
    /// `NSEvent.isARepeat` for key strokes; always `false` for clicks and gestures.
    public var isRepeat: Bool
    /// `SyntheticInput.isSynthetic(_:)` for keys and clicks; the source PID for gestures.
    public var isSynthetic: Bool
    /// Seconds since system boot (`NSEvent.timestamp`).
    public var timestamp: TimeInterval

    public init(kind: InputStroke.Kind,
                label: String?,
                modifiers: InputStroke.Modifiers = [],
                isRepeat: Bool = false,
                isSynthetic: Bool = false,
                timestamp: TimeInterval = 0) {
        self.kind = kind
        self.label = label
        self.modifiers = modifiers
        self.isRepeat = isRepeat
        self.isSynthetic = isSynthetic
        self.timestamp = timestamp
    }

    /// The same event `stroke` carries, label untouched.
    public init(_ stroke: InputStroke) {
        self.init(kind: stroke.kind,
                  label: stroke.label,
                  modifiers: stroke.modifiers,
                  isRepeat: stroke.isRepeat,
                  isSynthetic: stroke.isSynthetic,
                  timestamp: stroke.timestamp)
    }
}
