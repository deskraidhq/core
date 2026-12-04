import AppKit
import Foundation

// Compile with `swiftc -parse-as-library Scripts/probe-lifecycle.swift -o /tmp/helper-lifecycle`.
// Run with the path to a built DeskRaidHelper.app on a Mac with no helper already running:
//
//   /tmp/helper-lifecycle <DeskRaidHelper.app>             launch, reopen, quit; --no-capture
//   /tmp/helper-lifecycle --capture <DeskRaidHelper.app>   the same with the tap installed
//
// Without --capture no keys are captured: --no-capture is passed to both LaunchServices opens.
// With --capture the helper is opened as `open` does (activated, no arguments), so it also checks
// that a frontmost helper still runs its tap; that needs the bundle's Input Monitoring grant and
// reads the first status line from the helper's socket. Either way the bundle must be signed for
// team 9FMWXUVHRW: an ad-hoc helper cannot open its application-group container.
@main
struct LifecycleProbe {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    static let bundleIdentifier = "app.deskraid.helper"
    static let socketPath = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Group Containers/9FMWXUVHRW.app.deskraid/helper.sock").path

    @MainActor
    static func main() async {
        do {
            try await run()
        } catch {
            FileHandle.standardError.write(Data("FAIL: \(error)\n".utf8))
            exit(1)
        }
    }

    static func require(_ condition: Bool, _ message: String) throws {
        guard condition else { throw Failure(description: message) }
    }

    @MainActor
    static func run() async throws {
        var arguments = Array(CommandLine.arguments.dropFirst())
        let capture = arguments.first == "--capture"
        if capture { arguments.removeFirst() }
        guard arguments.count == 1 else {
            throw Failure(description: "usage: helper-lifecycle [--capture] <DeskRaidHelper.app>")
        }
        let url = URL(fileURLWithPath: arguments[0]).standardizedFileURL
        try require(!NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == bundleIdentifier
        }, "Quit the existing helper (and DeskRaid, which starts its own) before running this probe")

        func launch() async throws -> NSRunningApplication {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = capture
            configuration.arguments = capture ? [] : ["--no-capture"]
            return try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        }

        let first = try await launch()
        // The game can start its embedded helper (same bundle identifier) between the check above
        // and this launch; LaunchServices then answers with that process. Never quit it.
        guard first.bundleURL?.standardizedFileURL == url else {
            throw Failure(description: "LaunchServices answered with another helper at "
                          + "\(first.bundleURL?.path ?? "an unknown path"); quit it and run again")
        }
        defer { if !first.isTerminated { first.terminate() } }
        try await Task.sleep(for: .seconds(1))
        try require(!first.isTerminated, "helper exited during startup")
        let reopened = try await launch()
        try require(reopened.processIdentifier == first.processIdentifier,
                     "reopening should reach the running helper")
        if capture {
            let status = try firstLine(from: socketPath)
            let reply = (try? JSONSerialization.jsonObject(with: Data(status.utf8))) as? [String: Any]
            try require(reply?["tapRunning"] as? Bool == true,
                         "the tap is not running (grant Input Monitoring to this bundle): \(status)")
            print("ok: the tap runs with the helper opened as `open` does: \(status)")
        }
        let sent = first.terminate()
        try require(sent, "could not send the quit event to the helper")
        for _ in 0..<50 {
            if first.isTerminated { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        try require(first.isTerminated, "helper did not answer quit within 5 seconds")
        print("PASS: launched, reopened and quit the helper through LaunchServices"
              + (capture ? " with capture" : ""))
    }

    /// The status line the helper sends unasked on connect.
    static func firstLine(from path: String) throws -> String {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        try require(fd >= 0, "socket(): errno \(errno)")
        defer { close(fd) }
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        _ = withUnsafeMutableBytes(of: &address.sun_path) { raw in
            strlcpy(raw.baseAddress!.assumingMemoryBound(to: CChar.self), path, raw.count)
        }
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        try require(connected == 0, "connect(\(path)): errno \(errno)")
        var bytes: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 512)
        while !bytes.contains(0x0A) {
            let count = recv(fd, &buffer, buffer.count, 0)
            try require(count > 0, "no status line from the helper (recv: \(count), errno \(errno))")
            bytes.append(contentsOf: buffer[0..<count])
        }
        return String(decoding: bytes.prefix { $0 != 0x0A }, as: UTF8.self)
    }
}
