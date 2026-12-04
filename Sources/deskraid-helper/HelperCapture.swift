import AppKit
import CoreGraphics
import DeskRaidHelperCore
import DeskRaidInputKit

/// The helper's half of the tap: `KeyboardInputMonitor` itself, the app's code, used unchanged.
///
/// The monitor used to ask `NSApp` two questions — is our app active, and is this point over one of
/// our windows. The helper has no `NSApp`, so both are injected here and answered by PID, which is
/// what S0.3 measured: the same window server answers `CGWindowListCopyWindowInfo` the same way on
/// seven probe points, including the two that a naive bounds test gets wrong (one pixel outside the
/// frame, and the menu-bar strip). There is no second tap implementation to drift from the app's.
enum HelperCapture {

    /// The tap holds the monitor unretained (`Unmanaged.passUnretained(self)` in its callback), so
    /// the helper keeps the only strong reference for the life of the process.
    private static var monitor: KeyboardInputMonitor?

    /// Asks for the Input Monitoring grant. `KeyboardInputMonitor` only preflights, because in the
    /// app the prompt belongs to the app's own permission UI; the helper is the bundle that has to
    /// be switched on, so it is the bundle that asks. macOS shows the prompt once and never repeats
    /// an answered one, so the first `--capture` run is what puts DeskRaidHelper in the list (S0.1
    /// measured the row it writes). `main.swift` retries the tap every 2 s, but on hardware (BossRush
    /// build 74) a grant given after launch did not reach the running process: the game replaces the
    /// helper with a new one, which is what makes a late grant take effect.
    nonisolated static func requestGrant() -> Bool {
        CGRequestListenEventAccess()
    }

    /// Starts the tap and reports whether it is running: `false` means this Mac has not granted the
    /// bundle Input Monitoring, and the helper keeps serving the channel with `tapRunning: false`
    /// rather than exiting — the app shows that state and the player can still turn the switch on.
    @MainActor
    static func start(session: HelperSession, channel: HelperChannel) -> Bool {
        // Never "active": the helper has no window to type into, so a key is never the helper's own.
        // Since the helper is an AppKit application it can be made frontmost (`open` without
        // `-g`, System Settings' Quit & Reopen); asking `isFrontmost` here would then drop every key.
        let monitor = KeyboardInputMonitor(isAppActive: { false }, isOwnWindow: ownWindow(at:))
        let deliver: (InputStroke) -> Void = { stroke in
            channel.broadcast(session.record(RawStroke(stroke), from: frontmostBundleIdentifier()))
        }
        monitor.onKey = deliver
        monitor.onClick = deliver
        monitor.onGesture = deliver
        Self.monitor = monitor
        return monitor.start()
    }

    /// The app the stroke was typed into. `nil` for no frontmost application, which `PauseList`
    /// treats as "not a paused app" rather than as a secret one — the same rule the app already
    /// keeps for a missing identifier.
    nonisolated static func frontmostBundleIdentifier() -> String? {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    /// The helper's answer to "is this point over one of our windows": the topmost layer-0 window
    /// under the point, matched by owning PID. The list is front to back, so the first layer-0
    /// window that contains the point is the one that decides.
    nonisolated static func ownWindow(at point: CGPoint) -> Bool {
        let ownPID = Int(getpid())
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else { return false }
        for window in windows {
            guard let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  rect.contains(point),
                  let layer = window[kCGWindowLayer as String] as? Int, layer == 0,
                  let pid = window[kCGWindowOwnerPID as String] as? Int else { continue }
            return pid == ownPID
        }
        return false
    }

    /// Every on-screen window number this process owns, for the `own windows` request. A helper with
    /// no window of its own answers `[]`, which is the truthful answer for this shape of helper.
    nonisolated static func ownWindowNumbers() -> [Int] {
        let ownPID = Int(getpid())
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else { return [] }
        return windows.compactMap { window in
            guard let pid = window[kCGWindowOwnerPID as String] as? Int, pid == ownPID,
                  let number = window[kCGWindowNumber as String] as? Int else { return nil }
            return number
        }
    }
}
