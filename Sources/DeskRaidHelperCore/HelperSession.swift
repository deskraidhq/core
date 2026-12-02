import DeskRaidInputKit
import Foundation

/// The helper's state behind the protocol: the four requests answered, the three events decided,
/// and `paused` — "no client connected" — kept true by the channel reporting connections.
///
/// Thread-safe by one lock, deliberately: the tap calls `record(_:from:)` on the main thread while
/// the channel answers requests and broadcasts on its own thread, and neither the mode nor the
/// batcher may be read by two of them at once. Nothing here blocks on I/O or on another lock, so
/// holding it for the length of one request or one stroke is bounded.
///
/// `paused` is the one mode no client can observe while it is true: a client that asks is by
/// definition connected. It exists so a helper whose app quit stops delivering instead of
/// collecting strokes for nobody, and it is asserted by `Tests/…/HelperSessionTests`.
public nonisolated final class HelperSession: @unchecked Sendable {

    /// What a `status` reply reports as the helper's version: the bundle's, so it moves with the
    /// bundle and not with a second constant in the source.
    public let version: String

    private let lock = NSLock()
    private let managedKeys: () -> ManagedKeys
    private let ownWindows: () -> [Int]
    private let onConsentRequired: () -> Void

    private var pipeline: HelperPipeline
    private var clients = 0
    private var tapRunning = false

    /// `pipeline` is the helper's whole state; `managedKeys` is re-read on every request, so a
    /// forced value wins over a request without a restart. `ownWindows` and `onConsentRequired` are
    /// the two things the session cannot know: the helper's window numbers, and how this build asks
    /// the player for consent.
    public init(pipeline: HelperPipeline = HelperPipeline(),
                managedKeys: @escaping () -> ManagedKeys = {
                    ManagedKeys.read(from: SystemManagedPreferences())
                },
                ownWindows: @escaping () -> [Int] = { [] },
                onConsentRequired: @escaping () -> Void = {},
                version: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
                                   ?? "0.0.0") {
        self.pipeline = pipeline
        self.managedKeys = managedKeys
        self.ownWindows = ownWindows
        self.onConsentRequired = onConsentRequired
        self.version = version
        // No client has connected yet.
        reconcilePause()
    }

    /// The mode as the next `status` reply will report it.
    public var mode: HelperMode { locked { pipeline.mode } }

    public var connectedClients: Int { locked { clients } }

    /// A client connected. The helper leaves `paused` before it answers, so the greeting describes
    /// the state the client joins rather than the one its arrival ended.
    public func connect() {
        locked {
            clients += 1
            reconcilePause()
        }
    }

    /// A client went away. The last one leaving is what `paused` means.
    public func disconnect() {
        locked {
            clients = max(0, clients - 1)
            reconcilePause()
        }
    }

    /// Whether the tap is running, as `status` reports it. Set by the helper at launch: a sandboxed
    /// helper without the Input Monitoring grant starts, serves the channel and says `false`.
    public func setTapRunning(_ running: Bool) { locked { tapRunning = running } }

    /// One of the four requests, answered. The managed keys are re-read first, so
    /// `setLetters(true)` under a forced `DisableLetters` is refused instead of remembered as on.
    public func handle(_ request: HelperRequest) -> HelperReply {
        // A window-list query goes to the window server, not to the lock, and is asked for before
        // the lock is taken so a captured stroke is never held up behind it.
        let windows = request == .ownWindows ? ownWindows() : []

        let (reply, consentRequired) = locked { () -> (HelperReply, Bool) in
            // The managed keys are re-read per request, not per stroke: a forced value wins over
            // this request, and a stroke is never held up behind a preferences read.
            pipeline.apply(managedKeys())
            reconcilePause()
            switch request {
            case .ownWindows:
                return (.ownWindows(windows), false)
            case .status:
                return (.status(HelperStatus(mode: pipeline.mode, version: version,
                                             isTapRunning: tapRunning)), false)
            case .setLetters(let on):
                let change = pipeline.setLetters(on)
                return (.setLetters(change.mode), change.consentRequired)
            case .pauseList(let asking):
                let list = pipeline.pausedApps
                return (.pauseList(apps: list.bundleIdentifiers.sorted(),
                                   asked: asking.map { PausedApp(app: $0, paused: list.contains($0)) }),
                        false)
            case .setPauseList(let apps):
                // The player's list replaces theirs, but a managed `PausedApps` still overrides it:
                // `PauseList.replacing(with:)` is what applies the forced value, so an edit cannot
                // un-pause an app IT insists on keeping quiet.
                pipeline.replacePauseList(with: apps)
                let list = pipeline.pausedApps
                return (.setPauseList(list.bundleIdentifiers.sorted()), false)
            }
        }
        // Consent is asked once, outside the lock: `ModeMachine` decided it on the genuine
        // off → on, and asking may take as long as the prompt does.
        if consentRequired { onConsentRequired() }
        return reply
    }

    /// One captured stroke, reduced to what may leave. Empty while paused or for a paused app.
    ///
    /// Every accepting mode sends the same `stroke` event, whose label is a `SentStroke`'s: no mode
    /// sends the letter that was pressed. The socket has no peer authentication (S0.2), so a raw
    /// letter sent to "the app" would reach any local process that connects, without that process
    /// ever holding Input Monitoring of its own.
    public func record(_ stroke: RawStroke, from application: String?) -> [HelperEvent] {
        locked {
            reconcilePause()
            let output = pipeline.reduce(stroke, from: application)
            guard !output.isEmpty else { return [] }
            var events: [HelperEvent] = []
            if let sent = output.stroke {
                events.append(.stroke(sent))
            }
            if let batch = output.batch { events.append(.counts(batch)) }
            return events
        }
    }

    /// `isPaused` is asserted from the client count rather than assigned once at connect, because a
    /// managed block refuses both `pause()` and `resume()`: a block in force while a client connects
    /// leaves the flag where it was, and only the next reconciliation after the block lifts puts it
    /// right.
    ///
    /// A block in force with no client reports `mdmBlocked` rather than `paused`, because the block
    /// wins in `ModeMachine.mode`. The difference is invisible where it would matter: the events a
    /// `mdmBlocked` helper produces go to a client list that is empty.
    private func reconcilePause() {
        let paused = clients == 0
        if paused, !pipeline.modeMachine.isPaused { pipeline.pause() }
        if !paused, pipeline.modeMachine.isPaused { pipeline.resume() }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}
