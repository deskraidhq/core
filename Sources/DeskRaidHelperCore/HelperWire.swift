import DeskRaidInputKit
import Foundation

/// The helper protocol on the wire (#70, `Docs/InputPrivacy.md` "The helper protocol"): one JSON
/// object per line, both directions, over a socket in the application-group container.
///
/// Requests, the app's four and no others — the pause list has a second form that asks about one
/// app, which is the same request:
/// ```
/// {"request":"status"}
/// {"request":"setLetters","on":true}
/// {"request":"pause list"}
/// {"request":"pause list","app":"com.1password.1password"}
/// {"request":"set pause list","apps":["com.1password.1password",…]}
/// {"request":"own windows"}
/// ```
///
/// Replies, one per request and in the same order; a line that is not one of the four is answered
/// with the last one, which carries no input data:
/// ```
/// {"reply":"status","mode":"off","version":"0.1.0","tapRunning":false}
/// {"reply":"setLetters","mode":"on"}
/// {"reply":"pause list","apps":["com.1password.1password",…]}
/// {"reply":"pause list","apps":[…],"app":"com.apple.Terminal","paused":false}
/// {"reply":"own windows","windows":[]}
/// {"reply":"error","message":"not one of the four requests"}
/// ```
///
/// Events, pushed to every connected client, no request behind them:
/// ```
/// {"event":"stroke","stroke":{"kind":"keyDown","label":{"group":"A"},"modifiers":0,
///                             "repeat":false,"synthetic":false,"timestamp":12.5}}
/// {"event":"letters","stroke":{"kind":"keyDown","label":"A","modifiers":0,
///                              "repeat":false,"synthetic":false,"timestamp":12.5}}
/// {"event":"counts","batch":{"sequence":1,"totalPresses":500,"letters":{"A":12}}}
/// ```
///
/// A `stroke` event's `label` is one of `{"group":…}`, `{"literal":…}`, `{"shortcut":…}` or
/// `{"masked":…}`, and `null` for a stroke that has no label at all (a click, a gesture). A
/// `letters` event carries the label as the plain string that was pressed, and is only ever sent
/// while the mode is `on`.
///
/// `kind` is one string: `keyDown`, `flagsChanged`, `click.left`, `click.right`,
/// `click.other.<n>`, `gesture.discrete`, `gesture.scroll.<phase>.<momentum>`. `modifiers` is
/// `InputStroke.Modifiers`'s bitmask: 1 Command, 2 Control, 4 Option, 8 Shift, 16 Fn. `mode` is one
/// of `off`, `on`, `paused`, `mdmBlocked`.
///
/// The `batch` object is `KeyCountBatch`'s own `Codable` shape, written out by hand so one line has
/// one encoder.

/// A request the app may send. `init?(line:)` accepts exactly the five lines above (the pause list
/// with and without an app name) and `nil` for anything else.
public nonisolated enum HelperRequest: Equatable, Sendable {
    case status
    case setLetters(Bool)
    /// The list, and the app whose entry the caller wants answered — `nil` for the list alone.
    case pauseList(asking: String?)
    /// The player's edit of the pause list. A forced `PausedApps` still wins, in the pause list's own
    /// rules, so this cannot be used to un-pause an app IT insists on.
    case setPauseList([String])
    case ownWindows

    public init?(line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = object["request"] as? String else { return nil }
        switch name {
        case "status":
            self = .status
        case "setLetters":
            guard let on = object["on"] as? Bool else { return nil }
            self = .setLetters(on)
        case "pause list":
            self = .pauseList(asking: object["app"] as? String)
        case "set pause list":
            guard let apps = object["apps"] as? [String] else { return nil }
            self = .setPauseList(apps)
        case "own windows":
            self = .ownWindows
        default:
            return nil
        }
    }
}

/// What a `status` request is answered with: the four modes and no fifth, the helper's version, and
/// whether the tap is running — `false` until a human grants Input Monitoring.
public nonisolated struct HelperStatus: Equatable, Sendable {
    public let mode: HelperMode
    public let version: String
    public let isTapRunning: Bool

    public init(mode: HelperMode, version: String, isTapRunning: Bool) {
        self.mode = mode
        self.version = version
        self.isTapRunning = isTapRunning
    }
}

/// The app a `pause list` question is about, and the helper's answer for it.
public nonisolated struct PausedApp: Equatable, Sendable {
    public let app: String
    public let paused: Bool

    public init(app: String, paused: Bool) {
        self.app = app
        self.paused = paused
    }
}

public nonisolated enum HelperReply: Equatable, Sendable {
    case status(HelperStatus)
    case setLetters(HelperMode)
    /// The list in force; `asked` is present only when the request named an app.
    case pauseList(apps: [String], asked: PausedApp?)
    /// The list in force after an edit — the player's, or IT's when one is forced.
    case setPauseList([String])
    case ownWindows([Int])
    /// The one reply that is not an answer: a line that is not one of the four requests. It names
    /// no input and carries nothing, so it cannot become a fifth request path.
    case failure(String)

    public var line: String {
        switch self {
        case .status(let status):
            return Wire.line(["reply": "status", "mode": status.mode.rawValue,
                              "version": status.version, "tapRunning": status.isTapRunning])
        case .setLetters(let mode):
            return Wire.line(["reply": "setLetters", "mode": mode.rawValue])
        case .pauseList(let apps, let asked):
            var fields: [String: Any] = ["reply": "pause list", "apps": apps]
            if let asked {
                fields["app"] = asked.app
                fields["paused"] = asked.paused
            }
            return Wire.line(fields)
        case .setPauseList(let apps):
            return Wire.line(["reply": "set pause list", "apps": apps])
        case .ownWindows(let windows):
            return Wire.line(["reply": "own windows", "windows": windows])
        case .failure(let message):
            return Wire.line(["reply": "error", "message": message])
        }
    }
}

/// What the helper sends unprompted. `stroke` and `letters` carry the same event with the label's
/// type decided by the mode; `counts` carries totals only.
public nonisolated enum HelperEvent: Equatable, Sendable {
    case stroke(SentStroke)
    case letters(RawStroke)
    case counts(KeyCountBatch)

    public var line: String {
        switch self {
        case .stroke(let stroke):
            return Wire.line(["event": "stroke", "stroke": Wire.reducedStroke(stroke)])
        case .letters(let stroke):
            return Wire.line(["event": "letters", "stroke": Wire.rawStroke(stroke)])
        case .counts(let batch):
            return Wire.line(["event": "counts", "batch": [
                "sequence": Int(batch.sequence),
                "totalPresses": batch.totalPresses,
                "letters": batch.letters
            ]])
        }
    }
}

/// The one encoder. Keys are sorted, so a line is stable enough to paste into a report.
private nonisolated enum Wire {

    static func line(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            preconditionFailure("a protocol line is built from our own types and must be JSON-serialisable")
        }
        return text
    }

    static func reducedStroke(_ stroke: SentStroke) -> [String: Any] {
        var fields = fields(kind: stroke.kind, modifiers: stroke.modifiers, isRepeat: stroke.isRepeat,
                            isSynthetic: stroke.isSynthetic, timestamp: stroke.timestamp)
        let label: Any = stroke.label.map(label) ?? NSNull()
        fields["label"] = label
        return fields
    }

    static func rawStroke(_ stroke: RawStroke) -> [String: Any] {
        var fields = fields(kind: stroke.kind, modifiers: stroke.modifiers, isRepeat: stroke.isRepeat,
                            isSynthetic: stroke.isSynthetic, timestamp: stroke.timestamp)
        let label: Any = stroke.label ?? NSNull()
        fields["label"] = label
        return fields
    }

    private static func fields(kind: InputStroke.Kind, modifiers: InputStroke.Modifiers,
                               isRepeat: Bool, isSynthetic: Bool,
                               timestamp: TimeInterval) -> [String: Any] {
        ["kind": kindName(kind),
         "modifiers": Int(modifiers.rawValue),
         "repeat": isRepeat,
         "synthetic": isSynthetic,
         "timestamp": timestamp]
    }

    /// The label's case is the point of the type, so it is what the wire says: a reader can tell a
    /// replaced label from one that passed through without knowing any rule.
    private static func label(_ label: SentLabel) -> [String: String] {
        switch label {
        case .group(let representative): return ["group": String(representative.letter)]
        case .literal(let key): return ["literal": key.label]
        case .shortcut(let letter): return ["shortcut": String(letter)]
        case .masked(let masked): return ["masked": masked.label]
        }
    }

    private static func kindName(_ kind: InputStroke.Kind) -> String {
        switch kind {
        case .keyDown: return "keyDown"
        case .flagsChanged: return "flagsChanged"
        case .click(.left): return "click.left"
        case .click(.right): return "click.right"
        case .click(.other(let number)): return "click.other.\(number)"
        case .gesture(.discrete): return "gesture.discrete"
        case .gesture(.scroll(let phase, let momentum)): return "gesture.scroll.\(phase).\(momentum)"
        }
    }
}
