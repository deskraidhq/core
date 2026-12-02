import AppKit
import Foundation

/// A value-type snapshot of one physical or software-posted input event, built
/// by the tap callback and the app's local `NSEvent` monitor through the same
/// constructor. No AppKit event crosses the `KeyboardMonitoring` boundary:
/// consumers read this struct instead.
public nonisolated struct InputStroke: Codable, Equatable, Sendable {

    /// The event reduced to what the game and helper need. Gestures arrive
    /// already reduced by `GestureCounter`, so one scroll or trackpad gesture
    /// is a single stroke.
    public enum Kind: Codable, Equatable, Sendable {
        case keyDown
        case flagsChanged
        case click(ClickButton)
        case gesture(GestureKind)
    }

    public enum ClickButton: Codable, Equatable, Sendable {
        case left
        case right
        /// `number` is `NSEvent.buttonNumber`: 2 is the middle button, higher
        /// numbers are extra buttons.
        case other(Int)
    }

    public enum GestureKind: Codable, Equatable, Sendable {
        /// `phase`/`momentum` are the raw `kCGScrollWheelEvent` fields; only a
        /// gesture's beginning reaches here.
        case scroll(phase: Int64, momentum: Int64)
        /// Pinch, rotate, swipe or smart zoom.
        case discrete
    }

    /// The subset of `NSEvent.ModifierFlags` the game and helper consume.
    public struct Modifiers: OptionSet, Codable, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }

        init(flags: NSEvent.ModifierFlags) {
            var value: UInt = 0
            if flags.contains(.command) { value |= 1 << 0 }
            if flags.contains(.control) { value |= 1 << 1 }
            if flags.contains(.option)  { value |= 1 << 2 }
            if flags.contains(.shift)   { value |= 1 << 3 }
            if flags.contains(.function) { value |= 1 << 4 }
            self.init(rawValue: value)
        }

        public static let command = Modifiers(rawValue: 1 << 0)
        public static let control = Modifiers(rawValue: 1 << 1)
        public static let option  = Modifiers(rawValue: 1 << 2)
        public static let shift   = Modifiers(rawValue: 1 << 3)
        public static let fn      = Modifiers(rawValue: 1 << 4)
    }

    public var kind: Kind
    /// `KeyLabel.name(for:)` of the pressed key; `nil` when the key has no label. The `String` is
    /// what makes a pressed letter representable: `SentStroke` is the type the game moves to, whose
    /// label is the closed `SentLabel` set.
    public var label: String?
    public var modifiers: Modifiers
    /// `NSEvent.isARepeat` for key strokes; always `false` for clicks and gestures.
    public var isRepeat: Bool
    /// `SyntheticInput.isSynthetic(_:)` for keys and clicks; the source PID for gestures.
    public var isSynthetic: Bool
    /// Seconds since system boot (`NSEvent.timestamp`).
    public var timestamp: TimeInterval

    /// A key held with Command, Control or Option (`KeyboardAttackPolicy.isSpecialShortcut`).
    public var isShortcut: Bool {
        kind == .keyDown && !modifiers.intersection([.command, .control, .option]).isEmpty
    }

    /// Physical writing presses only (`WritingPress.counts(self)`).
    public var isWritingPress: Bool { WritingPress.counts(self) }

    /// Builds a stroke from its parts. One consumer needs it: a `letters` event from the helper
    /// carries the pressed label as a string and must arrive as the type every other consumer
    /// already reads (#74). The capture path keeps using `init?(event:)`.
    public init(kind: Kind, label: String?, modifiers: Modifiers, isRepeat: Bool,
                isSynthetic: Bool, timestamp: TimeInterval) {
        self.kind = kind
        self.label = label
        self.modifiers = modifiers
        self.isRepeat = isRepeat
        self.isSynthetic = isSynthetic
        self.timestamp = timestamp
    }

    /// The single `NSEvent` → `InputStroke` conversion, shared by the tap and
    /// the app's local monitor. Returns `nil` for event types the boundary does
    /// not carry (key ups, mouse ups, and non-input events).
    public init?(event: NSEvent) {
        let kind: Kind
        switch event.type {
        case .keyDown: kind = .keyDown
        case .flagsChanged: kind = .flagsChanged
        case .leftMouseDown: kind = .click(.left)
        case .rightMouseDown: kind = .click(.right)
        case .otherMouseDown: kind = .click(.other(event.buttonNumber))
        default: return nil
        }
        let isRepeat: Bool
        switch event.type {
        case .keyDown: isRepeat = event.isARepeat
        default: isRepeat = false
        }
        self.init(kind: kind,
                  label: KeyLabel.name(for: event),
                  modifiers: Modifiers(flags: event.modifierFlags),
                  isRepeat: isRepeat,
                  isSynthetic: SyntheticInput.isSynthetic(event),
                  timestamp: event.timestamp)
    }

    /// Builds a gesture stroke from the already-reduced `GestureCounter.Input`.
    public static func gesture(_ kind: GestureKind, synthetic: Bool, timestamp: TimeInterval) -> InputStroke {
        InputStroke(kind: .gesture(kind), label: nil, modifiers: [], isRepeat: false,
                    isSynthetic: synthetic, timestamp: timestamp)
    }
}
