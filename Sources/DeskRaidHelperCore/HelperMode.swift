import Foundation

/// The four states the helper reports and no others: a fifth state has no wire representation
/// (`Docs/InputPrivacy.md`, "The helper protocol").
///
/// `off` is not "the helper is off": the tap still runs and still delivers reduced strokes, with
/// every letter collapsed to its group's representative. `mdmBlocked` is the same payload with the
/// letter switch forced off. Only `paused` stops delivery.
public nonisolated enum HelperMode: String, CaseIterable, Codable, Equatable, Sendable {
    case off
    case on
    case paused
    case mdmBlocked

    /// Whether the helper delivers events in this mode. A paused helper delivers nothing; an
    /// `off` or `mdmBlocked` helper delivers the same anonymous strokes as `on` (the difference is
    /// which setting the app is allowed to hold, not what the helper can send).
    public var acceptsEvents: Bool { self != .paused }
}

/// The letter-switch state machine: the player's request, the whole-helper pause, and a managed
/// block, each an explicit field rather than hidden state. `mode` is derived from them, so the
/// only way to reach a mode is a named transition below.
///
/// The rules the privacy boundary depends on:
/// * a managed `DisableLetters` block wins over every request; `setLetters(true)` while blocked
///   returns `refused` and changes nothing, so `mode` is never `on` under a block;
/// * consent is raised by `setLetters(true)` only when the player's letter setting goes from
///   `false` to `true`. Construction never raises it, so launching a helper and restoring an
///   already-on setting ask nothing; a migration exception is an `init(lettersRequested: true)`
///   and asks nothing either;
/// * pausing is whole-helper only. The per-app pause list is a delivery filter in
///   `HelperPipeline`; an app in that list produces nothing and does not touch `mode`.
public nonisolated struct ModeMachine: Equatable, Sendable {

    /// The result of one transition. `mode` is the state after it; `consentRequired` is true only
    /// on the genuine off → on of the player's letter setting; `refused` is true when a managed
    /// block ignored the request.
    public struct Change: Equatable, Sendable {
        public let mode: HelperMode
        public let consentRequired: Bool
        public let refused: Bool

        public init(mode: HelperMode, consentRequired: Bool = false, refused: Bool = false) {
            self.mode = mode
            self.consentRequired = consentRequired
            self.refused = refused
        }
    }

    /// What the player asked the letter switch to be. Kept across a managed block, so removing the
    /// profile restores their choice rather than silently changing it.
    public private(set) var lettersRequested: Bool
    /// Whether the whole helper is paused. Not a per-app pause.
    public private(set) var isPaused: Bool
    /// Whether a managed `DisableLetters` value is in force. Checked first by `mode`.
    public private(set) var isManagedBlocked: Bool

    public var mode: HelperMode {
        if isManagedBlocked { return .mdmBlocked }
        if isPaused { return .paused }
        return lettersRequested ? .on : .off
    }

    /// `lettersRequested` is the persisted player setting, never a request: an `.on` instance is a
    /// restore or a migration exception and never asks for consent.
    public init(lettersRequested: Bool = false, isPaused: Bool = false, isManagedBlocked: Bool = false) {
        self.lettersRequested = lettersRequested
        self.isPaused = isPaused
        self.isManagedBlocked = isManagedBlocked
    }

    /// The app's `setLetters(on)` request. A managed block refuses it; otherwise a false → true
    /// letter setting raises consent exactly once, and an already-on request is a no-op.
    @discardableResult
    public mutating func setLetters(_ on: Bool) -> Change {
        if isManagedBlocked {
            return Change(mode: mode, refused: true)
        }
        if on {
            guard !lettersRequested else { return Change(mode: mode) }
            lettersRequested = true
            return Change(mode: mode, consentRequired: true)
        }
        guard lettersRequested else { return Change(mode: mode) }
        lettersRequested = false
        return Change(mode: mode)
    }

    /// Applies a forced `DisableLetters`: on enters `mdmBlocked`, off restores the player's own
    /// setting. Never raises consent — the player is not turning anything on.
    @discardableResult
    public mutating func setManagedBlock(_ blocked: Bool) -> Change {
        isManagedBlocked = blocked
        return Change(mode: mode)
    }

    /// Pauses or resumes the whole helper, not one app. A managed block wins over both: the mode
    /// stays `mdmBlocked` and the request is reported as refused.
    @discardableResult
    public mutating func pause() -> Change {
        if isManagedBlocked { return Change(mode: mode, refused: true) }
        isPaused = true
        return Change(mode: mode)
    }

    @discardableResult
    public mutating func resume() -> Change {
        if isManagedBlocked { return Change(mode: mode, refused: true) }
        isPaused = false
        return Change(mode: mode)
    }
}
