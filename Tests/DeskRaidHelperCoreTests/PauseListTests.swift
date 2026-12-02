import XCTest
@testable import DeskRaidHelperCore

/// The default pause list, the editable list, and the managed replacement rule.
final class PauseListTests: XCTestCase {

    private let passwordManagers = [
        "com.1password.1password",
        "com.bitwarden.desktop",
        "org.keepassxc.keepassxc",
        "com.dashlane.dashlane",
        "com.nordpass.nordpass",
        "me.proton.pass",
        "in.sinew.enpass-desktop"
    ]
    private let vpnClients = [
        "com.nordvpn.macos",
        "com.expressvpn.expressvpn",
        "ch.protonvpn.mac",
        "net.mullvad.vpn",
        "com.surfshark.vpnclient.macos",
        "com.privateinternetaccess.vpn"
    ]

    func testEveryDefaultIsPaused() {
        let list = PauseList.standard
        XCTAssertEqual(list.bundleIdentifiers.count, 13)
        for identifier in passwordManagers + vpnClients {
            XCTAssertTrue(list.contains(identifier), identifier)
        }
    }

    func testTheDefaultsCoverEveryFamilyThePlanNames() {
        for identifier in passwordManagers {
            XCTAssertTrue(PauseList.defaultBundleIdentifiers.contains(identifier), identifier)
        }
        for identifier in vpnClients {
            XCTAssertTrue(PauseList.defaultBundleIdentifiers.contains(identifier), identifier)
        }
    }

    func testTerminalsAreNotPaused() {
        // The game is typed into from a terminal; it is not a secret field. A terminal in this
        // list would silently stop the game counting its most common input.
        let terminals = [
            "com.apple.Terminal",
            "com.googlecode.iterm2",
            "dev.warp.Warp-Stable",
            "com.mitchellh.ghostty",
            "com.github.wez.wezterm",
            "co.zeit.hyper",
            "org.alacritty",
            "net.kovidgoyal.kitty"
        ]
        for identifier in terminals {
            XCTAssertFalse(PauseList.standard.contains(identifier), identifier)
        }
    }

    func testTheListIsEditable() {
        var list = PauseList(["com.example.secret"])
        let inserted = list.insert("com.example.other")
        XCTAssertTrue(inserted)
        XCTAssertFalse(list.insert("com.example.other"), "inserting twice is not new")
        XCTAssertTrue(list.contains("com.example.other"))

        XCTAssertTrue(list.remove("com.example.secret"))
        XCTAssertFalse(list.contains("com.example.secret"))
        XCTAssertFalse(list.remove("com.example.secret"))
    }

    func testInsertAndLookupTrimAndIgnoreCase() {
        var list = PauseList(["  Com.Example.Secret  "])
        XCTAssertTrue(list.contains("com.example.secret"))
        XCTAssertTrue(list.contains("  COM.EXAMPLE.SECRET "))

        list.insert(" com.Example.Other ")
        XCTAssertTrue(list.contains("com.example.other"))
    }

    func testEmptyAndBlankIdentifiersAreIgnored() {
        var list = PauseList()
        XCTAssertFalse(list.insert("   "))
        XCTAssertFalse(list.contains(""))
        XCTAssertFalse(list.contains(nil))
        XCTAssertTrue(list.bundleIdentifiers.isEmpty)
    }

    func testAForcedListReplacesThePlayersList() {
        let player = PauseList(["com.example.player"])
        let forced = player.replacing(with: ["com.example.forced"])

        XCTAssertTrue(forced.contains("com.example.forced"))
        XCTAssertFalse(forced.contains("com.example.player"), "the player's list is replaced, not merged")
        XCTAssertTrue(player.contains("com.example.player"), "the player's own list is unchanged")
        XCTAssertEqual(player.replacing(with: nil), player, "no forced value leaves the player alone")
    }

    func testAForcedEmptyListRemovesEveryPause() {
        let player = PauseList(["com.example.player"])
        let forced = player.replacing(with: [])
        XCTAssertTrue(forced.bundleIdentifiers.isEmpty)
        XCTAssertFalse(forced.contains("com.example.player"))
    }

    func testStandardIsBuiltFromTheDocumentedDefaults() {
        XCTAssertEqual(PauseList.standard, PauseList(PauseList.defaultBundleIdentifiers))
    }
}
