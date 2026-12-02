import DeskRaidInputKit
import XCTest
@testable import DeskRaidHelperCore

/// The session behind the protocol: the four requests answered, the three events decided, and
/// `paused` — "no client connected" — kept true by the channel.
///
/// The payload rules are asserted here rather than in the probe because they need a stroke, and a
/// stroke needs the Input Monitoring grant a human has to give; `Scripts/probe.swift` is what proves
/// the channel on an ungranted Mac.
final class HelperSessionTests: XCTestCase {

    /// The forced values a test can change between two requests, as a profile would.
    private final class ManagedKeysBox {
        var keys: ManagedKeys
        init(_ keys: ManagedKeys = ManagedKeys()) { self.keys = keys }
    }

    private func makeSession(pipeline: HelperPipeline = HelperPipeline(),
                             managed: ManagedKeysBox = ManagedKeysBox(),
                             windows: [Int] = [],
                             version: String = "0.0.0-test") -> HelperSession {
        HelperSession(pipeline: pipeline,
                      managedKeys: { managed.keys },
                      ownWindows: { windows },
                      version: version)
    }

    private func key(_ label: String, _ modifiers: InputStroke.Modifiers = []) -> RawStroke {
        RawStroke(kind: .keyDown, label: label, modifiers: modifiers)
    }

    private func statusMode(_ session: HelperSession) -> HelperMode? {
        guard case .status(let status) = session.handle(.status) else { return nil }
        return status.mode
    }

    // MARK: - paused means "no client connected"

    func testNoClientHasConnectedSoTheHelperIsPausedAndNothingLeaves() {
        let session = makeSession()

        XCTAssertEqual(session.mode, .paused)
        XCTAssertEqual(session.connectedClients, 0)
        XCTAssertEqual(session.record(key("A"), from: "com.apple.Terminal"), [],
                       "a helper with no client must not collect strokes for nobody")
    }

    func testTheFirstClientLiftsThePauseAndTheLastOneToLeaveRestoresIt() {
        let session = makeSession()

        session.connect()
        XCTAssertEqual(session.mode, .off)
        XCTAssertEqual(session.record(key("A"), from: "com.apple.Terminal").count, 1)

        session.connect()
        session.disconnect()
        XCTAssertEqual(session.connectedClients, 1)
        XCTAssertEqual(session.mode, .off, "one client leaving is not the helper pausing")

        session.disconnect()
        XCTAssertEqual(session.mode, .paused)
        XCTAssertEqual(session.record(key("A"), from: "com.apple.Terminal"), [])
    }

    func testTheStatusReplyOnConnectDescribesTheStateTheClientJoined() {
        let session = makeSession()

        XCTAssertEqual(session.mode, .paused)
        session.connect()
        XCTAssertEqual(statusMode(session), .off, "a client asking is a client connected")
    }

    // MARK: - the switch is not on the socket (#126)

    /// The socket accepts any local process, so it carries no power to change what is captured: the
    /// letters switch is not a request at all, and a line that asks for it is answered with the one
    /// reply that is not an answer (#126).
    func testTheLettersSwitchIsNotARequest() {
        XCTAssertNil(HelperRequest(line: #"{"request":"setLetters","on":true}"#))
        XCTAssertNil(HelperRequest(line: #"{"request":"setLetters","on":false}"#))

        let session = makeSession()
        session.connect()
        XCTAssertEqual(session.handle(.status).line.contains(#""mode":"off""#), true,
                       "nothing on the socket can move the mode off `off`")
    }

    func testAManagedBlockIsReportedAsTheMode() {
        let managed = ManagedKeysBox(ManagedKeys(disableLetters: true))
        let session = makeSession(managed: managed)
        session.connect()

        XCTAssertEqual(statusMode(session), .mdmBlocked)

        let delivered = session.record(key("A"), from: "com.apple.Terminal")
        XCTAssertEqual(delivered.count, 1, "a block changes the setting, not the delivery")
        guard case .stroke = delivered[0] else {
            return XCTFail("a blocked helper still sends reduced strokes, got \(delivered)")
        }
    }

    func testABlockThatLiftsWithAClientConnectedLeavesTheHelperDelivering() {
        // The case that only a reconciliation catches: `ModeMachine` refuses both `pause()` and
        // `resume()` under a block, so the no-client pause cannot be recorded while the block is in
        // force, and it must not survive it.
        let managed = ManagedKeysBox(ManagedKeys(disableLetters: true))
        let session = makeSession(managed: managed)

        session.connect()
        XCTAssertEqual(statusMode(session), .mdmBlocked)

        managed.keys = ManagedKeys(disableLetters: false)
        XCTAssertEqual(statusMode(session), .off, "the client is still connected: not paused")
        XCTAssertEqual(session.record(key("A"), from: "com.apple.Terminal").count, 1)
    }

    // MARK: - the three events

    func testALetterIsAReducedStrokeInEveryMode() throws {
        let session = makeSession()
        session.connect()

        let whileOff = session.record(key("Q"), from: "com.apple.Terminal")
        XCTAssertEqual(whileOff.count, 1)
        guard case .stroke(let reduced) = whileOff[0] else {
            return XCTFail("letters off must send the reduced stroke, got \(whileOff)")
        }
        let label = try XCTUnwrap(reduced.label)
        guard case .group(let representative) = label else {
            return XCTFail("a letter must arrive as a group, got \(label)")
        }
        XCTAssertEqual(representative.group, .qpy)
        // The representative is a member of the group, and a block's draw may pick the very letter
        // that was pressed (Q, P or Y for this group) — the property is that the *label case* is a
        // group, not that the character differs. Asserting otherwise made this test fail about one
        // run in three, which CI caught.
        XCTAssertTrue(LetterGroup.qpy.letters.contains(representative.letter),
                      "a representative is a member of its own group")

        // No mode changes the payload, and the socket cannot ask for one: every client receives
        // every event and the socket cannot tell the app from any other local process, so a raw
        // letter sent here would reach a process that never held Input Monitoring (#122, #126).
        let again = session.record(key("Q"), from: "com.apple.Terminal")
        XCTAssertEqual(again.count, 1)
        guard case .stroke(let repeated) = again[0], case .group = try XCTUnwrap(repeated.label) else {
            return XCTFail("a second stroke must still send a group, got \(again)")
        }
    }

    func testAHelperBlockedByManagedSettingsNeverSendsTheRawStroke() throws {
        // `mdmBlocked` and `off` are different settings and the same payload: reduced strokes only.
        let session = makeSession(managed: ManagedKeysBox(ManagedKeys(disableLetters: true)))
        session.connect()

        let delivered = session.record(key("Q"), from: "com.apple.Terminal")
        guard case .stroke(let reduced)? = delivered.first, case .group = try XCTUnwrap(reduced.label) else {
            return XCTFail("a blocked helper must send a group, got \(delivered)")
        }
    }

    func testAPausedAppProducesNothingInEitherMode() {
        let session = makeSession()
        session.connect()

        XCTAssertEqual(session.record(key("A"), from: "com.1password.1password"), [])
        XCTAssertEqual(session.mode, .off, "a paused app is a delivery filter, not a mode")
    }

    func testTheFiveHundredthPressCarriesTheBatch() {
        let session = makeSession()
        session.connect()

        var delivered: [HelperEvent] = []
        for _ in 0..<KeyCountBatcher.pressesPerBatch { delivered = session.record(key("A"), from: nil) }

        XCTAssertEqual(delivered.count, 2, "the 500th press sends the stroke and the batch")
        guard case .counts(let batch) = delivered[1] else {
            return XCTFail("expected a batch, got \(delivered)")
        }
        XCTAssertEqual(batch.sequence, 1)
        XCTAssertEqual(batch.totalPresses, 500)
        XCTAssertEqual(batch.letters, ["A": 500])
    }

    // MARK: - the other three requests

    func testPauseListCarriesThePlayersDefaultListAndAnswersANamedApp() {
        let session = makeSession()
        session.connect()

        guard case .pauseList(let apps, let unasked) = session.handle(.pauseList(asking: nil)) else {
            return XCTFail("expected the pause list")
        }
        XCTAssertTrue(apps.contains("com.1password.1password"))
        XCTAssertEqual(apps, PauseList.standard.bundleIdentifiers.sorted())
        XCTAssertNil(unasked, "an unasked list carries no answer")

        guard case .pauseList(_, let asked) = session.handle(.pauseList(asking: "COM.1Password.1Password")) else {
            return XCTFail("expected the pause list")
        }
        XCTAssertEqual(asked, PausedApp(app: "COM.1Password.1Password", paused: true),
                       "the entry is matched the way the list matches an identifier")
    }

    func testPauseListIsTheManagedListWhenOneIsForced() {
        let managed = ManagedKeysBox(ManagedKeys(pausedApps: ["com.example.secret"]))
        let session = makeSession(managed: managed)
        session.connect()

        guard case .pauseList(let apps, let asked) = session.handle(.pauseList(asking: "com.example.secret")) else {
            return XCTFail("expected the pause list")
        }
        XCTAssertEqual(apps, ["com.example.secret"])
        XCTAssertEqual(asked, PausedApp(app: "com.example.secret", paused: true))
    }

    func testOwnWindowsIsAnsweredFromTheInjectedNumbers() {
        let session = makeSession(windows: [42, 108])
        session.connect()

        XCTAssertEqual(session.handle(.ownWindows), .ownWindows([42, 108]))
    }

    func testStatusReportsTheVersionAndWhetherTheTapIsRunning() {
        let session = makeSession(version: "9.9.9")
        session.connect()

        guard case .status(let before) = session.handle(.status) else { return XCTFail("expected a status") }
        XCTAssertEqual(before, HelperStatus(mode: .off, version: "9.9.9", isTapRunning: false),
                       "an ungranted helper serves the channel and says so")

        session.setTapRunning(true)
        guard case .status(let after) = session.handle(.status) else { return XCTFail("expected a status") }
        XCTAssertEqual(after, HelperStatus(mode: .off, version: "9.9.9", isTapRunning: true))
    }
}
