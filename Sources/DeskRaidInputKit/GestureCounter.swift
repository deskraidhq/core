import Foundation

/// Counts each trackpad gesture once, however many events it sends. A trackpad scroll counts when the fingers
/// touch down (its phase begins), never its momentum; a mouse wheel, a pinch, a rotation or a swipe (Spaces and
/// Mission Control included) counts when it starts after a quiet moment.
public struct GestureCounter {
    /// A gap of events longer than this ends a gesture.
    static let quiet: TimeInterval = 0.35

    public enum Input: Equatable {
        case scroll(phase: Int64, momentum: Int64)   // kCGScrollWheelEventScrollPhase / MomentumPhase; 0 for a mouse wheel
        case gesture                                  // pinch, rotate, swipe, smart zoom
    }

    private var last: TimeInterval?

    public init() {}

    public mutating func counts(_ input: Input, at time: TimeInterval) -> Bool {
        defer { last = time }
        switch input {
        case .scroll(let phase, let momentum) where phase != 0 || momentum != 0:
            return phase == 1   // kCGScrollPhaseBegan; changes, ends and momentum belong to it
        default:
            return last.map { time - $0 > Self.quiet } ?? true
        }
    }
}
