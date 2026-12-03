import DeskRaidInputKit
import XCTest
@testable import DeskRaidHelperCore

/// The wire itself: the exact lines documented at the top of `HelperWire.swift`, read back as JSON.
/// A field that appears here and nowhere in that comment block is a protocol change, so these tests
/// assert whole key sets rather than individual values.
final class HelperWireTests: XCTestCase {

    private func object(_ line: String) throws -> [String: Any] {
        let data = try XCTUnwrap(line.data(using: .utf8))
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: - requests

    func testTheFourRequestsAreReadFromTheDocumentedLines() {
        XCTAssertEqual(HelperRequest(line: #"{"request":"status"}"#), .status)
        XCTAssertEqual(HelperRequest(line: #"{"request":"pause list"}"#), .pauseList(asking: nil))
        XCTAssertEqual(HelperRequest(line: #"{"request":"pause list","app":"com.1password.1password"}"#),
                       .pauseList(asking: "com.1password.1password"))
        XCTAssertEqual(HelperRequest(line: #"{"request":"own windows"}"#), .ownWindows)
    }

    func testALineThatIsNotOneOfTheFourIsRefused() {
        // `paused` is deliberately not a request: the helper decides it from the client count.
        for line in [#"{"request":"paused"}"#,
                     #"{"request":"give me the last 10 keys"}"#,
                     #"{"request":"setLetters"}"#,
                     #"{"request":"status""#,
                     "status",
                     ""] {
            XCTAssertNil(HelperRequest(line: line), "\(line) must not parse as a request")
        }
    }

    func testARequestSurvivesTheWhitespaceALineReaderLeaves() {
        XCTAssertEqual(HelperRequest(line: "  {\"request\":\"status\"}  \n"), .status)
    }

    // MARK: - events

    private func strokeObject(_ event: HelperEvent) throws -> [String: Any] {
        let json = try object(event.line)
        return try XCTUnwrap(json["stroke"] as? [String: Any])
    }

    func testAStrokeEventCarriesTheReducedLabelAndNoOtherField() throws {
        let representative = try XCTUnwrap(Representative(group: .a, letter: "A"))
        let event = HelperEvent.stroke(SentStroke(kind: .keyDown, label: .group(representative),
                                                  modifiers: [.shift], isRepeat: false,
                                                  isSynthetic: false, timestamp: 12.5))

        let json = try object(event.line)
        XCTAssertEqual(Set(json.keys), ["event", "stroke"])
        XCTAssertEqual(json["event"] as? String, "stroke")

        let stroke = try strokeObject(event)
        XCTAssertEqual(Set(stroke.keys), ["kind", "label", "modifiers", "repeat", "synthetic", "timestamp"])
        XCTAssertEqual(stroke["kind"] as? String, "keyDown")
        XCTAssertEqual(stroke["modifiers"] as? Int, 8, "shift is the fourth bit")
        XCTAssertEqual(stroke["repeat"] as? Bool, false)
        XCTAssertEqual(stroke["synthetic"] as? Bool, false)
        XCTAssertEqual(stroke["timestamp"] as? Double, 12.5)
        XCTAssertEqual(stroke["label"] as? [String: String], ["group": "A"])
    }

    func testTheLabelCaseIsOnTheWireSoAReaderCanTellReplacedFromPassedThrough() throws {
        func label(_ label: SentLabel, modifiers: InputStroke.Modifiers = []) throws -> [String: String]? {
            try strokeObject(.stroke(SentStroke(kind: .keyDown, label: label, modifiers: modifiers)))["label"]
                as? [String: String]
        }

        XCTAssertEqual(try label(.group(XCTUnwrap(Representative(group: .qpy, letter: "Q")))), ["group": "Q"])
        XCTAssertEqual(try label(.literal(.space)), ["literal": "Space"])
        XCTAssertEqual(try label(.literal(.function(4))), ["literal": "F4"])
        XCTAssertEqual(try label(.shortcut(.undo), modifiers: .command), ["shortcut": "undo"])
        XCTAssertEqual(try label(.masked(.digit)), ["masked": "1"])
        XCTAssertEqual(try label(.masked(.punctuation)), ["masked": "."])
        XCTAssertEqual(try label(.masked(.other)), ["masked": "altro"])

        // A click has no label at all: the field is present and null, so a stroke always has the same
        // six fields.
        let click = try strokeObject(.stroke(SentStroke(kind: .click(.left), label: nil)))
        XCTAssertEqual(Set(click.keys), ["kind", "label", "modifiers", "repeat", "synthetic", "timestamp"])
        XCTAssertTrue(click["label"] is NSNull)
    }

    func testACountsEventCarriesTheBatchOnly() throws {
        let event = HelperEvent.counts(KeyCountBatch(sequence: 3, totalPresses: 500, letters: ["A": 12, "Z": 1]))
        let json = try object(event.line)

        XCTAssertEqual(Set(json.keys), ["event", "batch"])
        XCTAssertEqual(json["event"] as? String, "counts")
        let batch = try XCTUnwrap(json["batch"] as? [String: Any])
        XCTAssertEqual(Set(batch.keys), ["sequence", "totalPresses", "letters"])
        XCTAssertEqual(batch["sequence"] as? Int, 3)
        XCTAssertEqual(batch["totalPresses"] as? Int, 500)
        XCTAssertEqual(batch["letters"] as? [String: Int], ["A": 12, "Z": 1])
    }

    func testAStrokeKindIsOneStringAreaderCanReadWithoutTheSwiftType() throws {
        func kind(_ kind: InputStroke.Kind) throws -> String? {
            try strokeObject(.stroke(SentStroke(kind: kind, label: nil)))["kind"] as? String
        }

        XCTAssertEqual(try kind(.keyDown), "keyDown")
        XCTAssertEqual(try kind(.flagsChanged), "flagsChanged")
        XCTAssertEqual(try kind(.click(.left)), "click.left")
        XCTAssertEqual(try kind(.click(.right)), "click.right")
        XCTAssertEqual(try kind(.click(.other(2))), "click.other.2")
        XCTAssertEqual(try kind(.gesture(.discrete)), "gesture.discrete")
        XCTAssertEqual(try kind(.gesture(.scroll(phase: 1, momentum: 0))), "gesture.scroll.1.0")
    }

    // MARK: - replies

    func testAStatusReplyCarriesTheModeTheVersionAndWhetherTheTapIsRunning() throws {
        let reply = HelperReply.status(HelperStatus(mode: .mdmBlocked, version: "1.2.3", isTapRunning: true))
        let json = try object(reply.line)

        XCTAssertEqual(Set(json.keys), ["reply", "mode", "version", "tapRunning"])
        XCTAssertEqual(json["reply"] as? String, "status")
        XCTAssertEqual(json["mode"] as? String, "mdmBlocked")
        XCTAssertEqual(json["version"] as? String, "1.2.3")
        XCTAssertEqual(json["tapRunning"] as? Bool, true)
    }

    func testEveryModeHasItsOwnStringAndThereAreFour() {
        XCTAssertEqual(HelperMode.allCases.map(\.rawValue), ["off", "on", "paused", "mdmBlocked"])
    }

    func testAPauseListReplyNamesNoAppUnlessOneWasAsked() throws {
        let unasked = try object(HelperReply.pauseList(apps: ["com.example.a"], asked: nil).line)
        XCTAssertEqual(Set(unasked.keys), ["reply", "apps"])
        XCTAssertEqual(unasked["reply"] as? String, "pause list")
        XCTAssertEqual(unasked["apps"] as? [String], ["com.example.a"])

        let asked = try object(HelperReply.pauseList(apps: ["com.example.a"],
                                                     asked: PausedApp(app: "com.example.b", paused: false)).line)
        XCTAssertEqual(Set(asked.keys), ["reply", "apps", "app", "paused"])
        XCTAssertEqual(asked["app"] as? String, "com.example.b")
        XCTAssertEqual(asked["paused"] as? Bool, false)
    }

    func testOwnWindowsReplyCarriesTheNumbers() throws {
        let json = try object(HelperReply.ownWindows([42, 108]).line)

        XCTAssertEqual(Set(json.keys), ["reply", "windows"])
        XCTAssertEqual(json["reply"] as? String, "own windows")
        XCTAssertEqual(json["windows"] as? [Int], [42, 108])
    }

    func testTheErrorReplyCarriesAMessageAndNoInput() throws {
        let json = try object(HelperReply.failure("not one of the four requests").line)

        XCTAssertEqual(Set(json.keys), ["reply", "message"])
        XCTAssertEqual(json["reply"] as? String, "error")
        XCTAssertEqual(json["message"] as? String, "not one of the four requests")
    }
    /// The fifth request: the player edits the list, and a forced list still wins.
    func testSetPauseListReplacesThePlayersListAndRespectsAManagedOne() throws {
        XCTAssertEqual(HelperRequest(line: #"{"request":"set pause list","apps":["com.apple.Terminal"]}"#),
                       .setPauseList(["com.apple.Terminal"]))
        XCTAssertNil(HelperRequest(line: #"{"request":"set pause list"}"#), "the list is required")

        let session = HelperSession(managedKeys: { ManagedKeys() })
        guard case .setPauseList(let apps) = session.handle(HelperRequest.setPauseList(["com.apple.Terminal"])) else {
            return XCTFail("an edit must be answered with the list in force")
        }
        XCTAssertTrue(apps.contains("com.apple.terminal"), "the player's own entries are normalised and kept")
        XCTAssertEqual(Set(apps), Set(PauseList.protectedBundleIdentifiers + ["com.apple.terminal"]),
                       "the protected families come back with every edit")
        XCTAssertFalse(session.handle(.pauseList(asking: "com.apple.Terminal")) == nil)

        // A managed list overrides the player's edit: the forced list is applied through the pipeline,
        // so an edit cannot un-pause an app IT insists on.
        let forcedSession = HelperSession(
            managedKeys: { ManagedKeys(pausedApps: ["com.1password.1password"]) })
        _ = forcedSession.handle(HelperRequest.setPauseList(["com.apple.Terminal"]))
        guard case .pauseList(let forced, _) = forcedSession.handle(.pauseList(asking: nil)) else {
            return XCTFail("the list must still answer")
        }
        XCTAssertEqual(forced, ["com.1password.1password"], "IT's list wins over the player's edit")
    }
}

/// #126: the socket has no peer authentication, so a list it receives may add to the player's
/// pauses and may never take a password manager or a VPN client out of them.
final class PauseListProtectionTests: XCTestCase {

    private func key(_ label: String) -> RawStroke {
        RawStroke(kind: .keyDown, label: label, modifiers: [])
    }

    func testAnEditCannotUnpauseAProtectedApp() throws {
        let session = HelperSession(managedKeys: { ManagedKeys() })
        XCTAssertEqual(session.record(key("A"), from: "com.1password.1password"), [],
                       "a vault key never leaves by default")

        // The attack: send a list that omits the vault.
        guard case .setPauseList(let apps) = session.handle(.setPauseList(["com.apple.Terminal"])) else {
            return XCTFail("an edit must be answered")
        }
        XCTAssertTrue(apps.contains("com.1password.1password"), "the vault is still paused after the edit")
        XCTAssertEqual(session.record(key("A"), from: "com.1password.1password"), [],
                       "the vault stays quiet: the edit could not strip its protection")
    }

    func testAnEditMayStillAddAndRemoveThePlayersOwnApps() {
        let session = HelperSession(managedKeys: { ManagedKeys() })
        _ = session.handle(.setPauseList(["com.example.one", "com.example.two"]))
        _ = session.handle(.setPauseList(["com.example.two"]))

        guard case .pauseList(let apps, let asked)? = Optional(session.handle(.pauseList(asking: "com.example.two")))
        else { return XCTFail("the list must answer") }
        XCTAssertTrue(apps.contains("com.example.two"))
        XCTAssertFalse(apps.contains("com.example.one"), "the player's own extras are theirs to remove")
        XCTAssertEqual(asked, PausedApp(app: "com.example.two", paused: true))
    }

    func testAForcedListStillReplacesEverything() {
        // A profile is the administrator's authority, not a socket edit: it may drop the vault.
        let forced = HelperSession(managedKeys: { ManagedKeys(pausedApps: ["com.example.only"]) })
        guard case .pauseList(let apps, _) = forced.handle(.pauseList(asking: nil)) else {
            return XCTFail("the list must answer")
        }
        XCTAssertEqual(apps, ["com.example.only"])
    }
}
