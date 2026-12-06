import AppKit
import Foundation

// Compile with `swiftc -parse-as-library Scripts/probe-lifecycle.swift -o /tmp/helper-lifecycle`.
// Run with the path to a built DeskRaidHelper.app on a Mac with no helper already running.
// No keys are captured: --no-capture is used for both LaunchServices opens.
@main
struct LifecycleProbe {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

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
        guard CommandLine.arguments.count == 2 else {
            throw Failure(description: "usage: helper-lifecycle <DeskRaidHelper.app>")
        }
        let url = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
        try require(!NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == "app.deskraid.helper"
        }, "Quit the existing helper before running this probe")

        func launch() async throws -> NSRunningApplication {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.arguments = ["--no-capture"]
            return try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        }

        let first = try await launch()
        defer { if !first.isTerminated { first.terminate() } }
        try await Task.sleep(for: .seconds(1))
        try require(!first.isTerminated, "helper exited during startup")
        let reopened = try await launch()
        try require(reopened.processIdentifier == first.processIdentifier,
                     "reopening should reach the running helper")
        let sent = first.terminate()
        try require(sent, "could not send the quit event to the helper")
        for _ in 0..<50 {
            if first.isTerminated { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        try require(first.isTerminated, "helper did not answer quit within 5 seconds")
        print("PASS: launched, reopened and quit the helper through LaunchServices")
    }
}
