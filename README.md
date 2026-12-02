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
| helper → app | `stroke` | a reduced `SentStroke`: `group` representative, exempt `literal` key name, `shortcut` letter while ⌘ or ⌃ is held, or a `masked` fixed label |
| helper → app | `letters` | a `RawStroke` — only while the mode is `on`, i.e. the player turned letters on |
| helper → app | `counts` | a `KeyCountBatch`: sequence, every labelled press in the window, per-letter totals |
| app → helper | `status` | mode (`off`/`on`/`paused`/`mdmBlocked`), version, whether the tap runs |
| app → helper | `setLetters(on)` | the per-Mac switch; a managed block wins |
| app → helper | `pause list` | app names, and whether a named app is paused |
| app → helper | `own windows` | the helper's own window numbers |

No request returns raw input, and no event carries the letter that was pressed. That is not a policy the helper
follows: `SentLabel` has no case for a live letter outside a held chord, and `KeyCountBatch` holds totals only, so the
capability does not exist to be misused.

The helper runs sandboxed with no network entitlement. It does not verify the caller's signature: macOS refuses
cross-process code inspection to a sandboxed process (both `SecCode` attribute lookups answer `100001`, `proc_pidpath`
is denied), and the application group is not a signature-gated secret. The boundary is the sandbox and the entitlement
set, and what a caller can obtain is reduced data.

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
