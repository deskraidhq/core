# DeskRaid input core

Public input core for [DeskRaid](https://deskraid.app) and its companion helper.
This repository currently holds one SwiftPM package:

- **`DeskRaidInputKit`** — the code that reads keys and pointer input (`KeyLabel`,
  `SyntheticInput`, `GestureCounter`, and the listen-only CGEvent tap capture). It is
  the boundary the privacy review checks.

  **Target state of the milestone** (tracked in `deskraidhq/bossrush`, milestone *Input
  privacy: public input core*): the game never receives *which* letter was pressed; keys
  reach it only as per-key counts in delayed batches. **That is not what this package
  does yet.** Today it hands the app an `NSEvent` per press (`KeyboardMonitoring.onKey`)
  and the app turns it into a key label itself, exactly as before the package existed.
  The reduced stroke type and the anonymiser land in later layers.

## The protocol the game speaks (frozen)

| Direction | Message | Carries |
|---|---|---|
| helper → app | `stroke` | a reduced `SentStroke`: `group` representative, exempt `literal` key name, `shortcut` chord class (`undo`/`close`/`clipboard`/`find`/`other`), or a `masked` fixed label |
| helper → app | `counts` | a `KeyCountBatch`: sequence, every labelled press in the window, per-letter totals |
| app → helper | `status` | mode (`off`/`on`/`paused`/`mdmBlocked`), version, whether the tap runs |
| app → helper | `pause list` | app names, and whether a named app is paused |
| app → helper | `set pause list` | the player's edited list, with the protected families added back; a forced `PausedApps` still wins |
| app → helper | `own windows` | the helper's own window numbers |

No request returns raw input, and no event carries the letter that was pressed. That is not a policy the helper
follows: `SentLabel` has no case for a live letter at all — a ⌘/⌃ chord carries only its class — and `KeyCountBatch`
holds totals only, so the capability does not exist to be misused.

The helper runs sandboxed with no network entitlement. It does not verify the caller's signature: macOS refuses
cross-process code inspection to a sandboxed process (both `SecCode` attribute lookups answer `100001`, `proc_pidpath`
is denied), and the application group is not a signature-gated secret. The boundary is the sandbox and the entitlement
set, and what a caller can obtain is reduced data.

## Managed settings for IT

`profiles/DeskRaidHelper.mobileconfig` is a starting point for a managed fleet. It carries two payloads:

- **Input Monitoring, pre-approved** (`com.apple.TCC.configuration-profile-policy`) for the helper, pinned to
  its exact designated requirement — the string `codesign -d -r-` prints for the released bundle, not a
  hand-written approximation. `AllowStandardUserToSetSystemService` lets an ordinary account run the helper,
  so the grant does not need an administrator's prompt.
- **The helper's managed settings** (`com.apple.ManagedClient.preferences`), in the helper's own
  preference domain because that is the only one a sandboxed process can read:

  | Key | Effect | Notes |
  |---|---|---|
  | `DisableLetters` | `true` forces the game to never receive a letter; the player's switch cannot override it | the managed block wins over any request, checked in `spec/InputPrivacy.tla` (`MdmPrecedence`) and measured on a real profile |
  | `PausedApps` | bundle identifiers whose keystrokes the helper drops | a forced list replaces the player's list; terminals are deliberately not paused by default |

Replace the organisation and identifier values, sign the profile with your MDM's certificate, and deliver it
through your MDM. An unsigned profile can still be installed by hand, which is how the spikes proved the
managed block.

The app reads its own managed keys (`DisableLeaderboard`, `DisableCloudSaves`, `DisableWorkspaces`) — those are
not in this profile because they belong to the application, not the helper. Both lists, with the owning
process for each, are in `Docs/InputPrivacy.md` of the app repository.

## What this does not protect

Saying plainly what a privacy claim does not cover is what makes the rest of it worth reading. Every limit below is
a chosen trade-off, not an oversight.

- **Timing between keys.** The helper does not delay or reorder events, so the game learns *when* you typed even
  though it cannot learn *which* letter. Held pauses, typing speed and conversation breaks are visible.
- **Word lengths.** Space and Return are passed through unchanged, because the game reads them by name. A sequence of
  anonymised letters ending at Space therefore preserves word lengths and line structure.
- **`A` is not hidden.** The anonymiser has 8 groups, and `A` is a group of one: it is the only vowel on the home row,
  so no other group can hold it without breaking the game's row and vowel rules. Every `A` arrives as `A`.
- **Per-letter totals.** Every 500 key presses the helper delivers a true A–Z count (that is what feeds the
  per-key stats), so your overall letter frequencies are visible to whoever reads the socket. Their order is not,
  but together with the group stream and the timing it narrows a guess (#127, still open).
- **DeskRaid's own windows.** The helper ignores input aimed at the game's own windows (so clicking the game does not
  strike). It has to identify those windows to do it, which means it knows they exist.
- **The migration exception.** If the app ships the silent "letters on" migration for existing players, those installs
  start with real letters until the player turns the switch off. That is a one-release exception, and it is written
  down here so it cannot quietly become permanent.
- **Process trust.** The helper cannot verify the signature of the process it is talking to: macOS refuses
  cross-process code inspection to a sandboxed process (both `SecCode` attribute lookups answer `100001`, and
  `proc_pidpath` is denied). The boundary is the sandbox plus this repository's entitlements, which is why the
  entitlements are checked in CI rather than trusted.

Nothing here is a promise about the binary. The model-checked spec (`spec/InputPrivacy.tla`) describes the design;
the entitlements gate and this source describe what ships.

## How to verify a build

```sh
git clone https://github.com/deskraidhq/core && cd core
swift test                       # the package and the helper's rules
Scripts/build-helper-bundle.sh   # assembles and signs Dist/DeskRaidHelper.app
Scripts/check-entitlements.sh "" Dist/DeskRaidHelper.app   # must allow the sandbox and this group only
swiftc -parse-as-library Scripts/probe-lifecycle.swift -o /tmp/helper-lifecycle
/tmp/helper-lifecycle Dist/DeskRaidHelper.app # launch, reopen, quit; no input capture
/tmp/helper-lifecycle --capture Dist/DeskRaidHelper.app # the same with the tap; needs the grant
shasum -a 256 DeskRaidHelper-*.zip   # compare with the .sha256 published beside it
mise run spec:input              # TLC over the design, including seven deliberately broken variants
```

For a released helper, `codesign -dvvv` should show the DeskRaid team, `codesign -d --entitlements -` should show
`app-sandbox` and one application group and nothing else, and the SHA-256 of the downloaded zip should match the
`.sha256` published beside it.

Run the lifecycle probe with no other helper running, and DeskRaid closed (it starts its own). It
opens the bundle through LaunchServices, opens it again to check that it answers reopen, and sends
the same quit event used by System Settings' Quit & Reopen and the game's relaunch path. The helper
uses an accessory `NSApplication` to dispatch these events alongside the event tap; a bare
`CFRunLoopRun` can serve the socket while appearing unresponsive to macOS. The bundle must be signed
for the DeskRaid team (Apple Development or Developer ID): an ad-hoc helper cannot open its
application-group container and exits at startup. If LaunchServices answers with a helper from
another path (the game's embedded one), the probe stops and leaves that helper running.

Without `--capture` the probe passes `--no-capture` and captures nothing. With `--capture` it opens
the helper as `open` does, activated and without arguments, then reads the helper's first status
line from its socket and requires `tapRunning: true`; it needs the bundle's Input Monitoring grant.
It checks that the tap is installed under `NSApplication.run()`, not that keys reach the game: type
in another app with the game hidden and watch the strokes arrive.

Being an AppKit application, the helper can become the frontmost app (`open` without `-g`, Quit &
Reopen). It has no window to type into, so it never treats itself as the active app: keys are
captured whichever app is in front, including the helper.

Launch arguments apply only when a new helper process starts. Reopening an existing helper ignores
new arguments: a process started with `--no-capture` stays in channel-only mode even if the game
opens it again. Quit that helper before returning to normal gameplay. The lifecycle probe quits its
helper on success and sends a quit event during cleanup after an error.

A windowless AppKit application is what App Nap throttles, and a throttled main run loop serves the
tap late enough for macOS to disable it. When it captures, the helper therefore holds a
user-initiated activity for its whole life (`userInitiatedAllowingIdleSystemSleep`: no App Nap, idle
system sleep still allowed); `--no-capture` holds none. Before releasing, check with the signed
helper that Activity Monitor's App Nap column reads "No" while capturing and while it waits for the
grant.

A grant given while the helper runs is retried every 2 s, but on hardware (BossRush build 74) it did
not reach the running process: the game quits the helper and opens a new one, which is the path that
makes a late grant work and the reason the helper must answer quit.

## Build and test

```sh
mise run build
mise run test
```

The package mirrors the app target's settings (Swift 5 language mode, default
MainActor isolation, macOS 14 deployment target) so moved types keep their isolation
semantics unchanged.

## Licence

<!-- TODO(#67): licence text needs a human reviewer before this repo is public. Do not invent terms here. -->
