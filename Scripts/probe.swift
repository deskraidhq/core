import Foundation

// A client for the helper protocol, written against the lines documented in
// Sources/DeskRaidHelperCore/HelperWire.swift and nothing else: no dependency on the package, so it
// reads the wire the way the app will in H7.
//
// It proves what can be proved on a Mac where nobody has granted Input Monitoring: the socket, the
// four requests, the mode machine and the payload rule that no raw letter is ever sent while the
// mode is off. A stroke needs the grant, so the strokes it observes are counted, not produced.
//
//   Scripts/build-helper-bundle.sh
//   open Dist/DeskRaidHelper.app
//   swiftc -sdk "$(xcrun --show-sdk-path)" -O -o /tmp/deskraid-helper-probe Scripts/probe.swift
//   /tmp/deskraid-helper-probe
//
// Exit status 0 means every check passed.

let applicationGroup = "9FMWXUVHRW.app.deskraid.spike"
let socketPath = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Group Containers/\(applicationGroup)/helper.sock").path

var failures = 0
var checks = 0

func check(_ name: String, _ passed: Bool, _ detail: String = "") {
    checks += 1
    if !passed { failures += 1 }
    let suffix = detail.isEmpty ? "" : " — \(detail)"
    print("\(passed ? "ok  " : "FAIL") \(checks) - \(name)\(suffix)")
}

func note(_ line: String) {
    print("     \(line)")
}

func socketAddress(for path: String) -> sockaddr_un {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    _ = withUnsafeMutableBytes(of: &address.sun_path) { raw in
        strlcpy(raw.baseAddress!.assumingMemoryBound(to: CChar.self), path, raw.count)
    }
    return address
}

func connect(to path: String) -> Int32? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else {
        print("FAIL socket(): errno \(errno)")
        return nil
    }
    var address = socketAddress(for: path)
    let connected = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
            Darwin.connect(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard connected == 0 else {
        print("FAIL connect(\(path)): errno \(errno). Is the helper running? open Dist/DeskRaidHelper.app")
        close(fd)
        return nil
    }
    return fd
}

final class Client {
    let fd: Int32
    private var buffer = Data()
    private(set) var lettersEvents = 0
    private(set) var strokeEvents = 0
    private(set) var countEvents = 0

    init(fd: Int32) { self.fd = fd }

    deinit { close(fd) }

    func send(_ line: String) {
        let bytes = Array((line + "\n").utf8)
        var offset = 0
        while offset < bytes.count {
            let written = bytes[offset...].withUnsafeBytes { raw in
                Darwin.send(fd, raw.baseAddress, raw.count, 0)
            }
            if written <= 0 { return }
            offset += written
        }
    }

    /// One line, or `nil` on timeout or close. The timeout is short so a missed reply fails a check
    /// instead of hanging a terminal.
    func readLine(timeout: TimeInterval = 5) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if let newline = buffer.firstIndex(of: 0x0A) {
                let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
                buffer.removeSubrange(buffer.startIndex...newline)
                return line
            }
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { return nil }
            var timeoutValue = timeval(tv_sec: Int(remaining),
                                       tv_usec: Int32((remaining - remaining.rounded(.down)) * 1_000_000))
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeoutValue,
                       socklen_t(MemoryLayout<timeval>.size))
            var chunk = [UInt8](repeating: 0, count: 4096)
            let count = recv(fd, &chunk, chunk.count, 0)
            guard count > 0 else { return nil }
            buffer.append(contentsOf: chunk[0..<count])
        }
    }

    /// Counts one line if it is an event, and says nothing about it: events carry no reply.
    @discardableResult
    func countIfEvent(_ object: [String: Any]?) -> Bool {
        guard let kind = object?["event"] as? String else { return false }
        switch kind {
        case "letters": lettersEvents += 1
        case "stroke": strokeEvents += 1
        case "counts": countEvents += 1
        default: break
        }
        return true
    }

    /// The next line that is not an event, counting the events that arrive before it.
    func readReply() -> [String: Any]? {
        while let line = readLine() {
            guard let data = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if countIfEvent(object) { continue }
            return object
        }
        return nil
    }

    /// Sends a request and returns its reply.
    func request(_ line: String) -> [String: Any]? {
        send(line)
        return readReply()
    }

    /// Reads for `seconds` without asking anything, counting the events that arrive.
    func dwell(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            guard let line = readLine(timeout: 0.2) else { continue }
            guard let data = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            countIfEvent(object)
        }
    }
}

print("probe: connecting to \(socketPath)")
guard let fd = connect(to: socketPath) else {
    print("\nPROBE FAILED: no helper listening")
    exit(1)
}
let client = Client(fd: fd)

// 1. On connect the helper reports `status` unasked.
let greeting = client.readReply() // nothing sent: the greeting is unasked
let greetingIsStatus = greeting?["reply"] as? String == "status"
check("the helper greets a new client with status", greetingIsStatus)
if let greeting {
    note("greeting: \(greeting)")
}
let tapRunning = greeting?["tapRunning"] as? Bool
let version = greeting?["version"] as? String

check("the greeting carries a version", (version ?? "").isEmpty == false, version ?? "none")
check("the greeting says whether the tap is running", tapRunning != nil, String(describing: tapRunning))
check("the greeting's mode is one of the four",
      ["off", "on", "paused", "mdmBlocked"].contains(greeting?["mode"] as? String ?? ""))

// 2. `status` asked for, and it agrees with the greeting.
let status = client.request(#"{"request":"status"}"#)
check("status is answered", status?["reply"] as? String == "status")
check("status reports the same mode as the greeting", status?["mode"] as? String == greeting?["mode"] as? String)
check("status has no field the protocol does not name",
      Set(status?.keys.map { "\($0)" } ?? []) == ["reply", "mode", "version", "tapRunning"],
      "\(Set(status?.keys.map { "\($0)" } ?? []))")

// 3. `pause list`, with and without an app named.
let list = client.request(#"{"request":"pause list"}"#)
let apps = list?["apps"] as? [String] ?? []
check("pause list is answered", list?["reply"] as? String == "pause list")
check("the list holds the player's default entries",
      apps.contains("com.1password.1password"), "\(apps.count) entries")
check("an unasked list carries no answer", list?["app"] == nil && list?["paused"] == nil)

let paused = client.request(#"{"request":"pause list","app":"com.1password.1password"}"#)
check("the list answers for a paused app", paused?["paused"] as? Bool == true)
check("the answer echoes the app it is about", paused?["app"] as? String == "com.1password.1password")
let notPaused = client.request(#"{"request":"pause list","app":"com.example.not-a-password-manager"}"#)
check("the list answers for an app it does not pause", notPaused?["paused"] as? Bool == false)

// 4. `own windows`.
let windows = client.request(#"{"request":"own windows"}"#)
check("own windows is answered", windows?["reply"] as? String == "own windows")
check("own windows is a list of numbers", windows?["windows"] as? [Int] != nil,
      "\(windows?["windows"] ?? "none")")

// 5. The letter switch, and the payload rule that follows it.
check("letters start off", status?["mode"] as? String == "off" || status?["mode"] as? String == "mdmBlocked",
      "mode \(status?["mode"] ?? "none")")
let turnedOn = client.request(#"{"request":"setLetters","on":true}"#)
check("setLetters(true) replies with the resulting mode", turnedOn?["reply"] as? String == "setLetters")
check("setLetters(true) makes the mode on or mdmBlocked",
      ["on", "mdmBlocked"].contains(turnedOn?["mode"] as? String ?? ""),
      "mode \(turnedOn?["mode"] ?? "none")")
check("the reply is the mode and nothing else",
      Set(turnedOn?.keys.map { "\($0)" } ?? []) == ["reply", "mode"])
let again = client.request(#"{"request":"setLetters","on":true}"#)
check("asking twice changes nothing", again?["mode"] as? String == turnedOn?["mode"] as? String)

// With letters on, nothing is collected here: no grant, no stroke. What matters is which event kind
// would carry one, and that is asserted in HelperSessionTests where a stroke can be fed by hand.
client.dwell(0.5)
check("no letters event while the switch is on but nothing is captured", client.lettersEvents == 0)

let turnedOff = client.request(#"{"request":"setLetters","on":false}"#)
check("setLetters(false) makes the mode off", turnedOff?["mode"] as? String == "off",
      "mode \(turnedOff?["mode"] ?? "none")")

client.dwell(1.0)
check("no letters event while the mode is off", client.lettersEvents == 0,
      "\(client.strokeEvents) strokes, \(client.countEvents) batches")
check("the helper sent no raw label at all", client.lettersEvents == 0)

// 6. There is no fifth request: `paused` and a "last N keys" query are both refused.
for line in [#"{"request":"paused"}"#, #"{"request":"give me the last 10 keys"}"#] {
    let refused = client.request(line)
    check("\(line) is refused", refused?["reply"] as? String == "error")
    check("the refusal carries no input", Set(refused?.keys.map { "\($0)" } ?? []) == ["reply", "message"])
}

// 7. A second client is accepted: the channel is not single-shot.
client.send(#"{"request":"status"}"#)   // the first connection is still open
let second = connect(to: socketPath).map(Client.init(fd:))
check("a second client can connect while the first is open", second != nil)
if let second, let secondGreeting = second.readReply() {
    check("the second client is greeted with status", secondGreeting["reply"] as? String == "status")
}
check("the first client is still served", client.request(#"{"request":"status"}"#)?["reply"] as? String == "status")

print("")
if let tapRunning, tapRunning == false {
    note("tapRunning is false: this Mac has not granted app.deskraid.helper Input Monitoring, so no")
    note("stroke was captured. The payload rule that a stroke follows is asserted without the grant in")
    note("HelperSessionTests; what a granted run adds is real strokes arriving on this socket.")
}
print("\(checks - failures)/\(checks) checks passed")
print(failures == 0 ? "PROBE PASSED" : "PROBE FAILED (\(failures))")
exit(failures == 0 ? 0 : 1)
