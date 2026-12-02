import DeskRaidInputKit

/// What one captured stroke produces for the protocol: the reduced `SentStroke` to send now, a
/// `KeyCountBatch` when the stroke completed the 500th writing press, or neither.
public nonisolated struct HelperOutput: Equatable, Sendable {
    public let stroke: SentStroke?
    public let batch: KeyCountBatch?

    public init(stroke: SentStroke? = nil, batch: KeyCountBatch? = nil) {
        self.stroke = stroke
        self.batch = batch
    }

    /// Nothing leaves: the helper is paused or the frontmost app is on the pause list.
    public static let empty = HelperOutput()

    public var isEmpty: Bool { stroke == nil && batch == nil }
}

/// The helper's testable core, with no tap, socket or bundle around it: the mode machine, the
/// player's pause list, the managed overrides, the anonymiser and the batcher in one place.
///
/// `reduce(_:from:)` is the single path from a captured stroke to what the protocol sends, the
/// helper-side counterpart of `GameViewModel.received(_:)` on the app side. It decides once whether
/// the source app is paused, feeds the batcher from the pre-anonymised stroke, and only then
/// reduces the label. Nothing here reads the clock, the keyboard, a profile or a real app, so the
/// rules can be tested without any of them.
public nonisolated struct HelperPipeline {

    public private(set) var modeMachine: ModeMachine
    public private(set) var managedKeys: ManagedKeys
    /// The player's editable list. The managed list replaces it for delivery without overwriting
    /// it, so removing a profile gives the player their edits back.
    public var playerPauseList: PauseList

    private var anonymiser: Anonymiser
    private var batcher: KeyCountBatcher

    public init(modeMachine: ModeMachine = ModeMachine(),
                playerPauseList: PauseList = .standard,
                managedKeys: ManagedKeys = ManagedKeys(),
                anonymiser: Anonymiser = Anonymiser(),
                batcher: KeyCountBatcher = KeyCountBatcher()) {
        self.modeMachine = modeMachine
        self.playerPauseList = playerPauseList
        self.managedKeys = managedKeys
        self.anonymiser = anonymiser
        self.batcher = batcher
        self.modeMachine.setManagedBlock(managedKeys.disableLetters)
    }

    public var mode: HelperMode { modeMachine.mode }

    /// The list in force: the managed list when one is forced, otherwise the player's own.
    public var pausedApps: PauseList { playerPauseList.replacing(with: managedKeys.pausedApps) }

    /// The letters switch as the state machine models it. No request on the socket reaches this
    /// (`HelperSession` refuses `setLetters`), and since #122 the payload is identical in every
    /// mode, so it survives only as the rule its own tests and the spec pin down.
    @discardableResult
    public mutating func setLetters(_ on: Bool) -> ModeMachine.Change {
        modeMachine.setLetters(on)
    }

    /// A pause-list edit from the socket, which cannot authenticate its caller: the player's extras
    /// are replaced wholesale, the protected families are added back whatever the caller sent, and a
    /// managed `PausedApps` still overrides both through `pausedApps` (#126).
    public mutating func replacePauseList(with apps: [String]) {
        playerPauseList = PauseList(apps).addingProtected()
    }

    /// A whole-helper pause, not a per-app one.
    @discardableResult
    public mutating func pause() -> ModeMachine.Change { modeMachine.pause() }
    @discardableResult
    public mutating func resume() -> ModeMachine.Change { modeMachine.resume() }

    /// Re-reads the managed keys: a forced `DisableLetters` enters or leaves `mdmBlocked`, and a
    /// forced `PausedApps` starts or stops replacing the player's list.
    @discardableResult
    public mutating func apply(_ keys: ManagedKeys) -> ModeMachine.Change {
        managedKeys = keys
        return modeMachine.setManagedBlock(keys.disableLetters)
    }

    /// The one reduction: a captured stroke and the bundle identifier of the app that was
    /// frontmost. `nil` means the source is unknown or the helper's own surface, which is not a
    /// paused app.
    public mutating func reduce(_ stroke: RawStroke, from application: String?) -> HelperOutput {
        guard mode.acceptsEvents else { return .empty }
        guard !pausedApps.contains(application) else { return .empty }

        let batch = batcher.record(stroke)
        return HelperOutput(stroke: anonymiser.anonymise(stroke), batch: batch)
    }
}
