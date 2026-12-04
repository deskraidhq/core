import AppKit
import Foundation

// Compile with `swiftc -parse-as-library Scripts/probe-lifecycle.swift -o /tmp/helper-lifecycle`.
// Run with the path to a built DeskRaidHelper.app on a Mac with no helper already running.
// No keys are captured: --no-capture is used for both LaunchServices opens.
@main
struct LifecycleProbe {
    @MainActor
    static func main() async throws {
        guard CommandLine.arguments.count == 2 else {
            fatalError("usage: helper-lifecycle <DeskRaidHelper.app>")
        }
        let url = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
        precondition(!NSWorkspace.shared.runningApplications.contains {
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
        precondition(!first.isTerminated, "helper exited during startup")
        let reopened = try await launch()
        precondition(reopened.processIdentifier == first.processIdentifier,
                     "reopening should reach the running helper")
        precondition(first.terminate(), "helper refused the quit event")
        for _ in 0..<50 {
            if first.isTerminated { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        precondition(first.isTerminated, "helper did not answer quit within 5 seconds")
        print("PASS: launched, reopened and quit the helper through LaunchServices")
    }
}
