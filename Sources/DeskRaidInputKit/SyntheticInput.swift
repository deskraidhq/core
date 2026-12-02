import AppKit
import Foundation

/// Tells software-posted input (autoclickers, AppleScript, macro tools, remote desktop) from hardware input.
/// Synthetic attacks still work in local play; they are only left out of the leaderboard count.
public enum SyntheticInput {
    /// Events from hardware carry source PID 0; software posters stamp their own PID. Unverified on all
    /// hardware (see Docs/Leaderboard.md, open questions): set `BOSSRUSH_LOG_EVENT_SOURCE=1` in a Debug build
    /// and type, click, run an autoclicker and an AppleScript `keystroke` to compare.
    public nonisolated static func isSynthetic(sourcePID: Int64) -> Bool { sourcePID != 0 }

    /// A press of the Strike button or Space shortcut. A real one arrives with a key or mouse event; an
    /// Accessibility `AXPress` (UI scripting) leaves no current event, or a stale one of another kind, and must not
    /// count at full speed on the board.
    public nonisolated static func isSyntheticPress(_ event: NSEvent?) -> Bool {
        guard let event else { return true }
        switch event.type {
        case .keyDown, .flagsChanged, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
            return isSynthetic(event)
        default:
            return true
        }
    }

    public nonisolated static func isSynthetic(_ event: NSEvent?) -> Bool {
        guard let cgEvent = event?.cgEvent else { return false }
        let pid = cgEvent.getIntegerValueField(.eventSourceUnixProcessID)
        #if DEBUG
        if ProcessInfo.processInfo.environment["BOSSRUSH_LOG_EVENT_SOURCE"] == "1" {
            print("[event-source] type=\(event?.type.rawValue ?? 0) sourcePID=\(pid) targetPID=\(cgEvent.getIntegerValueField(.eventTargetUnixProcessID)) synthetic=\(isSynthetic(sourcePID: pid))")
        }
        #endif
        return isSynthetic(sourcePID: pid)
    }
}
