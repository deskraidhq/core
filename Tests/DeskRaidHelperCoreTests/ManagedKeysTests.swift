import XCTest
@testable import DeskRaidHelperCore

/// The two managed keys, read through an injected source so no test needs a profile installed.
final class ManagedKeysTests: XCTestCase {

    private struct FakeSource: ManagedPreferenceSource {
        var flags: [String: Bool] = [:]
        var lists: [String: [String]] = [:]

        func forcedFlag(forKey key: String) -> Bool? { flags[key] }
        func forcedStrings(forKey key: String) -> [String]? { lists[key] }
    }

    func testTheKeysAreTheOnesTheProfileNames() {
        XCTAssertEqual(ManagedKeys.disableLettersKey, "DisableLetters")
        XCTAssertEqual(ManagedKeys.pausedAppsKey, "PausedApps")
    }

    func testAnUnmanagedProcessGetsTheDefaults() {
        let keys = ManagedKeys.read(from: FakeSource())
        XCTAssertFalse(keys.disableLetters)
        XCTAssertNil(keys.pausedApps, "nil means the player's list stays in force")
    }

    func testAForcedDisableLettersIsRead() {
        let keys = ManagedKeys.read(from: FakeSource(flags: ["DisableLetters": true]))
        XCTAssertTrue(keys.disableLetters)
    }

    func testAForcedFalseDisableLettersIsNotABlock() {
        let keys = ManagedKeys.read(from: FakeSource(flags: ["DisableLetters": false]))
        XCTAssertFalse(keys.disableLetters)
    }

    func testAForcedPausedAppsListIsRead() {
        let keys = ManagedKeys.read(from: FakeSource(lists: ["PausedApps": ["com.example.a", "com.example.b"]]))
        XCTAssertEqual(Set(keys.pausedApps ?? []), ["com.example.a", "com.example.b"])
    }

    func testAForcedEmptyPausedAppsListIsNotNil() {
        let keys = ManagedKeys.read(from: FakeSource(lists: ["PausedApps": []]))
        XCTAssertEqual(keys.pausedApps, [], "a forced empty list must replace the player's list")
    }

    func testAReaderWithNoBundleIdentifierReadsNothing() {
        let reader = SystemManagedPreferences(bundleIdentifier: "")
        XCTAssertNil(reader.forcedFlag(forKey: ManagedKeys.disableLettersKey))
        XCTAssertNil(reader.forcedStrings(forKey: ManagedKeys.pausedAppsKey))
    }

    func testAForcedDisableLettersPutsThePipelineInMdmBlocked() {
        let keys = ManagedKeys.read(from: FakeSource(flags: ["DisableLetters": true]))
        var pipeline = HelperPipeline(managedKeys: keys)
        XCTAssertEqual(pipeline.mode, .mdmBlocked)
        XCTAssertTrue(pipeline.setLetters(true).refused)
    }
}
