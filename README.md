# DeskRaid input core

Public input core for [DeskRaid](https://deskraid.app) and its companion helper.
This repository currently holds one SwiftPM package:

- **`DeskRaidInputKit`** — the code that reads keys and pointer input (`KeyLabel`,
  `SyntheticInput`, `GestureCounter`, and the listen-only CGEvent tap capture). It is
  the boundary the privacy review checks: the game never receives *which* letter was
  pressed; keys reach it only as per-key counts in delayed batches.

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
