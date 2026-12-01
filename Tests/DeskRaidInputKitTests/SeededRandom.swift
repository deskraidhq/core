import Foundation

/// Deterministic draws in `0..<1` from one seed (SplitMix64), so a block-shuffle test replays the
/// same mapping on every run instead of depending on the system RNG. `nonisolated(unsafe)`
/// because `Anonymiser` takes its draws from a nonisolated closure; the tests use one instance at
/// a time, on one thread.
final class SeededRandom {
    nonisolated(unsafe) private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    nonisolated func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) * 0x1.0p-53
    }

    /// An uppercase letter drawn uniformly, for streams that read like typing.
    nonisolated func letter() -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        return String(alphabet[Int(next() * Double(alphabet.count))])
    }
}
