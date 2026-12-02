import CoreFoundation
import Foundation

/// Where a forced preference is read from. The production reader is
/// `SystemManagedPreferences`; tests pass a fake, so no test needs a profile installed.
public nonisolated protocol ManagedPreferenceSource {
    /// The forced boolean for `key`, or `nil` when the key is not managed.
    func forcedFlag(forKey key: String) -> Bool?
    /// The forced list for `key`, or `nil` when the key is not managed. An empty array is a forced
    /// empty list and is distinct from `nil`.
    func forcedStrings(forKey key: String) -> [String]?
}

/// The two keys the helper owns (`Docs/InputPrivacy.md`, "The helper protocol"):
///
/// * `DisableLetters` — forced true puts the mode machine in `mdmBlocked`; `setLetters(true)` is
///   refused while it is in force;
/// * `PausedApps` — forced replaces the player's pause list, including with an empty list.
///
/// Both live in the helper's own bundle-id domain: S0.4 measured that a sandboxed process sees a
/// forced value only through `CFPreferencesCopyAppValue` against its own identifier.
public nonisolated struct ManagedKeys: Equatable, Sendable {
    public static let disableLettersKey = "DisableLetters"
    public static let pausedAppsKey = "PausedApps"

    public let disableLetters: Bool
    public let pausedApps: [String]?

    public init(disableLetters: Bool = false, pausedApps: [String]? = nil) {
        self.disableLetters = disableLetters
        self.pausedApps = pausedApps
    }

    /// Reads both keys through an injected source. An absent `DisableLetters` is false and an
    /// absent `PausedApps` leaves the player's list alone.
    public static func read(from source: ManagedPreferenceSource) -> ManagedKeys {
        ManagedKeys(
            disableLetters: source.forcedFlag(forKey: disableLettersKey) ?? false,
            pausedApps: source.forcedStrings(forKey: pausedAppsKey)
        )
    }
}

/// The production reader: the helper's own bundle-id domain, read with `CFPreferencesCopyAppValue`
/// (the only route a sandboxed process has — S0.4).
public nonisolated struct SystemManagedPreferences: ManagedPreferenceSource {
    public let domain: String

    /// `domain` defaults to the process's own bundle identifier, which is what the sandbox exposes.
    /// A process with no bundle identifier reads nothing.
    public init(bundleIdentifier: String? = Bundle.main.bundleIdentifier) {
        self.domain = bundleIdentifier ?? ""
    }

    public func forcedFlag(forKey key: String) -> Bool? {
        guard let value = value(forKey: key) else { return nil }
        if let number = value as? NSNumber { return number.boolValue }
        if let flag = value as? Bool { return flag }
        guard let text = value as? String else { return nil }
        switch text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "true", "yes", "on": return true
        case "0", "false", "no", "off": return false
        default: return nil
        }
    }

    public func forcedStrings(forKey key: String) -> [String]? {
        guard let value = value(forKey: key) else { return nil }
        if let strings = value as? [String] { return strings }
        if let array = value as? [Any] { return array.compactMap { $0 as? String } }
        guard let text = value as? String else { return nil }
        return text
            .split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private func value(forKey key: String) -> CFPropertyList? {
        guard !domain.isEmpty else { return nil }
        return CFPreferencesCopyAppValue(key as CFString, domain as CFString)
    }
}
