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
// alive even though the helper has no windows or Dock icon.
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
        // The player grants the helper while it runs (onboarding sends them to System Settings), and
        // the preflight turns true in-process. Retry until it does and tell every client, so the
        // grant takes effect without anyone relaunching anything.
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
application.run()
