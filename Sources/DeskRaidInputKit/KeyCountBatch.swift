import Foundation

/// What the helper delivers when the game may not see the letters themselves: how often each letter
/// was pressed, plus the total of every key press, under a sequence number that makes a redelivered
/// batch a no-op.
///
/// Letters only, because digits and punctuation reach the game as fixed masks (`1`, `.`, `altro`) and
/// only the 26 letters have a per-key row and an achievement to grow.
public nonisolated struct KeyCountBatch: Codable, Equatable, Sendable {

    /// Rises by one per batch the helper produces. A consumer applies a batch only when its sequence
    /// is above the last one it applied, so a retried delivery cannot count the same presses twice.
    public let sequence: UInt64

    /// Every key press counted since the previous batch, letters and every other key included: the
    /// total the game keeps on its own, so it never stops counting while the letters are anonymous.
    public let totalPresses: Int

    /// Per-letter totals, keyed by the uppercase label `KeyLabel.name(for:)` produces: `"A"`…`"Z"`.
    /// A key the game has no letter row for does not belong here.
    public let letters: [String: Int]

    public init(sequence: UInt64, totalPresses: Int, letters: [String: Int]) {
        self.sequence = sequence
        self.totalPresses = totalPresses
        self.letters = letters
    }
}
