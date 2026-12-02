import DeskRaidInputKit
import Foundation

/// Accumulates key presses and emits one `KeyCountBatch` every 500 of them.
///
/// The counter reads the stroke the tap produced, before `Anonymiser` replaces its label. It counts
/// the same presses the app counts for its own total (`lifetimeKeyPresses`): every labelled
/// key-down or modifier press that is not a repeat. Counting only *writing* presses would make the
/// total-key trophies advance more slowly once the helper is the reader, because the app counts
/// Return, Tab, the arrows, the function keys and the modifiers too.
///
/// A batch therefore carries:
/// * `totalPresses` — every labelled press in the window, not just the writing ones;
/// * `letters` — the subset that was an A–Z key, keyed exactly as `KeyLabel.name(for:)` writes it;
/// * `sequence` — one per emitted batch, strictly above the previous one.
///
/// The partial window stays here. There is no flush: the 500th press is the only delivery point,
/// so a batch is never a partial sum. `startingSequence` lets the next layer restore the last
/// emitted number after a restart; without that the app's `KeyCountBatch.sequence` guard would
/// ignore every batch of a new process.
public nonisolated struct KeyCountBatcher: Equatable, Sendable {

    /// Writing presses per batch.
    public static let pressesPerBatch = 500

    /// The sequence of the last batch emitted; `startingSequence` when none has been emitted yet.
    public private(set) var lastSequence: UInt64
    /// Writing presses accumulated since the last batch. Exposed for tests and for a status view;
    /// it is never delivered on its own.
    public private(set) var pendingPresses = 0
    /// Letters accumulated since the last batch, keyed by the uppercase label `KeyLabel` produces.
    public private(set) var pendingLetters: [String: Int] = [:]

    public init(startingSequence: UInt64 = 0) {
        self.lastSequence = startingSequence
    }

    /// Counts one stroke and returns the batch the 500th press completes, or `nil` for every other
    /// stroke. Repeats, clicks, gestures and unlabelled strokes leave the window untouched.
    public mutating func record(_ stroke: RawStroke) -> KeyCountBatch? {
        guard stroke.kind == .keyDown || stroke.kind == .flagsChanged,
              !stroke.isRepeat, stroke.label != nil else { return nil }

        pendingPresses += 1
        if let label = stroke.label?.uppercased(), label.count == 1, let letter = label.first,
           ("A"..."Z").contains(letter) {
            pendingLetters[label, default: 0] += 1
        }

        guard pendingPresses == Self.pressesPerBatch else { return nil }

        lastSequence += 1
        let batch = KeyCountBatch(sequence: lastSequence,
                                  totalPresses: pendingPresses,
                                  letters: pendingLetters)
        pendingPresses = 0
        pendingLetters.removeAll(keepingCapacity: true)
        return batch
    }
}
