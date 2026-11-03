# Contributing to Shortcake

Thanks for helping! Bug reports, ideas and code are all welcome.

## Reporting bugs and asking for features

Use the [issue forms](https://github.com/dwc-s/Shortcake/issues/new/choose).
For bugs, the most useful things to include are: your macOS version, Shortcake's
version (menu bar icon › Settings, or Finder › Get Info), the app you were typing
in, and the exact steps.

## Building

See "Building from source" in the [README](README.md). In short: Xcode 26+, copy
`Config/Local.xcconfig.example` to `Config/Local.xcconfig` and set your team (or
leave it out and re-grant the Accessibility permission after each build), then
press Run.

The app runs on macOS 14 and later, so check new APIs against that.

## How the code is laid out

- `Shortcake/Model/` – plain data and logic with no system dependencies: macros
  and settings (`Models.swift`), saving and change tracking (`MacroStore.swift`),
  abbreviation and suggestion matching (`AbbreviationMatcher.swift`), fill-ins
  (`Template.swift`), sync merging (`SyncMerge.swift`), starter macros
  (`Examples.swift`).
- `Shortcake/System/` – talking to macOS:
  - `KeyboardMonitor.swift` watches typing in every app through an event tap
    (needs the Accessibility permission) and decides when to expand or suggest.
  - `HotKeyCenter.swift` registers global keyboard shortcuts.
  - `TextInserter.swift` sends key presses and pastes, restoring the clipboard.
  - `ICloudSync.swift` reads and writes the iCloud Drive file.
  - `Permissions.swift`, `KeyNames.swift`.
- `Shortcake/MacroRunner.swift` – runs one macro at a time: fill-ins, prompts,
  insertion, undo.
- `Shortcake/Panels/` – popups that never pull you out of the app you're typing
  in: quick search, the fill-in prompt, the suggestion list.
- `Shortcake/Views/` – the editor and settings windows (SwiftUI).
- `Shortcake/AppController.swift` and `WindowManager.swift` tie it together.

The project uses Swift 6 with main-actor isolation by default. Model types are
marked `nonisolated` so sync can merge them off the main thread. Anything that
might block (file coordination with iCloud, slow apps over Accessibility) must
stay off the main thread or use a short timeout, because the keyboard monitor
runs there and a stall delays typing everywhere.

## Testing your change

There's no automated test suite yet, so please try your change by hand in a
couple of apps (TextEdit and a browser cover most cases), including:

- an abbreviation at the start of a line, after punctuation, and with capitals;
- Delete right after an expansion;
- a `{cursor}` macro and an `{input:…}` macro;
- the suggestion list (↑↓, Tab, Esc).

To try sync without touching your real iCloud Drive, point it at any folder:

```sh
defaults write io.github.dwc-s.Shortcake SyncFolderOverride /tmp/shortcake-sync
```

(`defaults delete io.github.dwc-s.Shortcake SyncFolderOverride` undoes it.) Two
copies of the library in that folder from different "Macs" can be simulated by
editing the JSON file while the app is running.

## Sending changes

1. Fork the repository and make a branch.
2. Keep each pull request to one change, and match the style of the code around
   it: short comments that explain *why*, plain names.
3. Describe what you changed and how you tested it.

By contributing, you agree that your contribution is licensed under the
GPL-3.0-or-later, the same as the rest of Shortcake. Add the SPDX header to any
new source file:

```swift
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s and contributors
```
