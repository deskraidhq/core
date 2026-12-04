import AppKit
import DeskRaidHelperCore
import Foundation

/// `deskraid-helper` is the executable inside `Dist/DeskRaidHelper.app`, started by the app through
/// LaunchServices. The bundle is not packaging: S0.1 measured that Input Monitoring is keyed by the
/// bundle identifier, so `open`-ing the bundle is granted where exec'ing this binary directly is
/// not. Launching the inner binary by hand is a debugging aid that proves the channel and nothing
/// about the tap.
///
/// It captures by default: a helper that has to be told to read keys is a helper that silently
/// does nothing when the app launches it and its arguments are lost — which is exactly what
/// happened the first time the app launched the released bundle.
/// ```
/// open Dist/DeskRaidHelper.app                 serve the channel and capture
/// open Dist/DeskRaidHelper.app --args --no-capture   channel only, for a machine without the grant
/// ```

func note(_ line: String) {
    FileHandle.standardError.write(Data((line + "\n").utf8))
}

let arguments = Set(CommandLine.arguments.dropFirst())
let capture = !arguments.contains("--no-capture")

// LaunchServices and System Settings send open/quit Apple events to this bundle. A bare
// CFRunLoop does not dispatch them, so macOS treats an otherwise healthy helper as hung and
// cannot perform "Quit & Reopen" after granting Input Monitoring. Keep an AppKit application
// alive even though the helper has no windows or Dock icon. Being an application, it can now be
// activated; `HelperCapture` therefore never treats the helper as the app keys are typed into.
let application = NSApplication.shared
application.setActivationPolicy(.accessory)

let session = HelperSession(ownWindows: HelperCapture.ownWindowNumbers)

let channel: HelperChannel
do {
    channel = try HelperChannel(session: session)
    try channel.start()
} catch {
    note("fatal: \(error)")
    exit(2)
}
note("deskraid-helper \(session.version) listening on \(channel.socketPath)")

/// Keeps App Nap off for as long as the helper captures. A windowless AppKit application is exactly
/// what App Nap throttles, and a throttled main run loop serves the tap late: macOS then disables
/// the tap (`tapDisabledByTimeout`) and keys are lost. Idle system sleep stays allowed; the
/// activity is never ended because capture lasts until the process quits, and `--no-capture`
/// never begins it.
let captureActivity: NSObjectProtocol? = capture
    ? ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                            reason: "DeskRaid Helper serves its keyboard tap")
    : nil

if capture {
    let granted = HelperCapture.requestGrant()
    note("capture: Input Monitoring grant \(granted ? "reported granted" : "not granted yet; grant DeskRaidHelper in System Settings › Privacy & Security › Input Monitoring")")
    // `main.swift`'s top-level code runs on the main thread, which is where a CGEvent tap installs
    // its run-loop sources and where the monitor must be built.
    let running = MainActor.assumeIsolated {
        HelperCapture.start(session: session, channel: channel)
    }
    session.setTapRunning(running)
    note(running
         ? "capture: tap running"
         : "capture: no Input Monitoring grant for this bundle (CGPreflightListenEventAccess) — serving the channel only")
    if !running {
        // Best effort: the player grants the helper while it runs (onboarding sends them to System
        // Settings). On hardware (BossRush build 74) the preflight did not turn true in-process, so
        // the game quits this helper and opens a new one, which now answers that quit. The retry
        // is kept for a macOS that does deliver the grant in-process; it tells every client if so.
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { timer in
            let started = MainActor.assumeIsolated { HelperCapture.start(session: session, channel: channel) }
            guard started else { return }
            timer.invalidate()
            session.setTapRunning(true)
            channel.broadcastStatus()
            note("capture: grant arrived, tap running")
        }
    }
} else {
    note("capture: off (--no-capture)")
}

// AppKit dispatches lifecycle events and the tap's main-run-loop sources; the channel uses its
// own threads. In particular, NSRunningApplication.terminate() now receives a quit reply.
withExtendedLifetime(captureActivity) { application.run() }
