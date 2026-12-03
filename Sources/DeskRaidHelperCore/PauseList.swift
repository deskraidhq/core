import Foundation

/// The applications whose keystrokes the helper drops entirely: no stroke and no batch entry leaves
/// for a paused app. Terminals are deliberately absent — the game is typed into from a terminal as
/// often as from anywhere else, and a terminal is not a secret field.
///
/// A bundle identifier is compared case-insensitively after trimming, because that is how
/// `NSRunningApplication.bundleIdentifier` is matched in practice and how a managed value may be
/// written by hand.
public nonisolated struct PauseList: Equatable, Sendable {

    /// The default list: password managers and VPN clients, the two families where a keystroke is
    /// either a secret or a network action the game must not count. One entry per line so the
    /// reason for each is reviewable.
    public static let defaultBundleIdentifiers: [String] = [
        "com.1password.1password",          // 1Password 8: vault unlock and password fields.
        "com.bitwarden.desktop",            // Bitwarden desktop: vault unlock and password fields.
        "org.keepassxc.keepassxc",          // KeePassXC: the master password field.
        "com.dashlane.dashlane",            // Dashlane: vault unlock and password fields.
        "com.nordpass.nordpass",            // NordPass: vault unlock and password fields.
        "me.proton.pass",                   // Proton Pass: vault unlock and password fields.
        "in.sinew.enpass-desktop",          // Enpass: the master password field.
        "com.nordvpn.macos",                // NordVPN: connection and account credentials.
        "com.expressvpn.expressvpn",        // ExpressVPN: connection and account credentials.
        "ch.protonvpn.mac",                 // Proton VPN: connection and account credentials.
        "net.mullvad.vpn",                  // Mullvad VPN: account number and connection controls.
        "com.surfshark.vpnclient.macos",    // Surfshark: connection and account credentials.
        "com.privateinternetaccess.vpn"     // Private Internet Access: connection and credentials.
    ]

    /// The families no edit may drop: the socket accepts a pause list from any local process (it has
    /// no peer authentication), so a client that is not the app must not be able to un-pause the
    /// secret fields by sending a shorter list (#126). A forced `PausedApps` is a profile and may
    /// replace them; a player or a stranger may not.
    public static let protectedBundleIdentifiers = defaultBundleIdentifiers

    /// The list a player starts with.
    public static let standard = PauseList(defaultBundleIdentifiers)

    /// Normalised bundle identifiers; `bundleIdentifiers` is the public spelling.
    public private(set) var bundleIdentifiers: Set<String>

    public init(_ bundleIdentifiers: [String] = []) {
        self.bundleIdentifiers = Set(bundleIdentifiers.compactMap(Self.normalised))
    }

    /// Whether `bundleIdentifier` is paused. `nil` — no frontmost app, a helper surface, an app
    /// with no bundle — is not paused: a missing identifier must not silently wander into the
    /// secret-app branch.
    public func contains(_ bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier, let key = Self.normalised(bundleIdentifier) else { return false }
        return bundleIdentifiers.contains(key)
    }

    /// Adds an identifier to the player's list. Returns whether it was new.
    @discardableResult
    public mutating func insert(_ bundleIdentifier: String) -> Bool {
        guard let key = Self.normalised(bundleIdentifier) else { return false }
        return bundleIdentifiers.insert(key).inserted
    }

    /// Removes an identifier from the player's list. Returns whether it was present.
    @discardableResult
    public mutating func remove(_ bundleIdentifier: String) -> Bool {
        guard let key = Self.normalised(bundleIdentifier) else { return false }
        return bundleIdentifiers.remove(key) != nil
    }

    /// This list with the protected families added back, for the one path that takes a list from an
    /// unauthenticated client: `set pause list` may add apps and remove the player's own extras, and
    /// may never remove a password manager or a VPN client (#126).
    public func addingProtected() -> PauseList {
        var combined = self
        for identifier in PauseList.protectedBundleIdentifiers { combined.insert(identifier) }
        return combined
    }

    /// The managed list when it is forced, the player's own list otherwise. A forced empty list is
    /// still a forced value: it replaces the player's list with nothing.
    public func replacing(with managed: [String]?) -> PauseList {
        guard let managed else { return self }
        return PauseList(managed)
    }

    private static func normalised(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.isEmpty ? nil : trimmed
    }
}
