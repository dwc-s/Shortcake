# Shortcake

A free, open-source text expander for macOS. Type a short abbreviation in any app
and Shortcake replaces it with the full text: `btwn` → `between`, `addr` → your
address, `sig` → your email signature. It lives in the menu bar.

- **Abbreviations that behave**: they fire when you finish the word (Space, Tab,
  Return or punctuation) and only on whole words, so `btwn` hidden inside a longer
  word never fires. Capitals carry over: `Btwn` → `Between`, `BTWN` → `BETWEEN`.
  Press Delete right after an expansion to undo it.
- **Several abbreviations per macro**: `btwn` and `betw` can both give `between`.
- **Suggestions while you type**: when the start of a word matches two or more
  macros (`ma` → `mama`, `mammo`), a list appears under the text cursor.
  ↑↓ choose, Tab inserts, Esc dismisses.
- **Keyboard shortcuts**: give any macro a key combo to insert it anywhere.
- **Quick search**: press ⌥Space, type part of a macro's name, press Return.
- **Fill-ins**: today's date, the time, your clipboard, where the cursor should end
  up, or a value Shortcake asks you for each time.
- **iCloud sync** between your Macs, through iCloud Drive.
- **Groups**, **blocked apps**, **pause**, **import/export**, start at login, and an
  optional quiet sound.

Requires macOS 14 Sonoma or later.

## Install

1. Download the latest `Shortcake-<version>.dmg` from
   [Releases](https://github.com/dwc-s/Shortcake/releases).
2. Open it and drag **Shortcake** to **Applications**.
3. Open Shortcake. macOS asks to allow it **Accessibility** access (System Settings ›
   Privacy & Security › Accessibility). Shortcake needs this to see the
   abbreviations you type and to type the replacement for you.

## Using it

Click the Shortcake icon in the menu bar (a cake with one slice pulled out) and
choose **Edit Macros…**. Select a macro to change its abbreviations, shortcut and
text, or press **+** to add one.

### Fill-ins

| Write          | Get                                              |
| -------------- | ------------------------------------------------ |
| `{date}`       | Today's date, in the format set in Settings      |
| `{date:MMM d}` | Today's date in your own format                  |
| `{time}`       | The current time                                 |
| `{clipboard}`  | Whatever you last copied                         |
| `{cursor}`     | Where the text cursor ends up after inserting    |
| `{input:Name}` | Asks you for "Name" each time the macro runs     |

Date codes: `yyyy` year, `MM`/`MMM`/`MMMM` month, `d` day, `EEEE` weekday,
`h:mm a` 12-hour time, `HH:mm` 24-hour time.

### Syncing between Macs

Turn on **Settings › Sync › Sync with iCloud Drive** on each Mac. Macros, groups
and settings are kept in iCloud Drive › Shortcake. If a macro is changed on two
Macs before they sync, the most recent change wins. Start-at-login stays separate
on each Mac.

### Good to know

- Nothing fires in password fields: macOS hides typing there from every app.
- Text is inserted by pasting. Your clipboard is put back half a second later.
- Everything Shortcake knows lives in `~/Library/Application Support/Shortcake/`
  (and in iCloud Drive › Shortcake if you turn sync on). It doesn't connect to
  anything else.
- Settings › Backup exports and imports your macros as a file.

## Building from source

You need Xcode 26 or later.

```sh
git clone https://github.com/dwc-s/Shortcake.git
cd Shortcake
cp Config/Local.xcconfig.example Config/Local.xcconfig   # then set your team ID in it
open Shortcake.xcodeproj
```

Press Run in Xcode, or build from Terminal:

```sh
xcodebuild -project Shortcake.xcodeproj -scheme Shortcake -configuration Release -derivedDataPath build build
```

Setting your Apple team in `Config/Local.xcconfig` is optional. Without it, builds
are signed to run only on your Mac, and macOS asks for the Accessibility
permission again after each rebuild. With it, macOS remembers the permission.

See [CONTRIBUTING.md](CONTRIBUTING.md) for how the code is laid out and how to
send changes.

## Releasing (maintainers)

`scripts/release.sh` builds, signs with a Developer ID certificate, notarizes
(Apple's malware check, so the download opens without warnings), and packages a
`.dmg`. One-time setup:

1. In Xcode › Settings › Accounts, select your team, click **Manage
   Certificates…**, then **+** › **Developer ID Application**.
2. Make an app-specific password at [account.apple.com](https://account.apple.com)
   (Sign-In and Security › App-Specific Passwords), then save it for the script:

   ```sh
   xcrun notarytool store-credentials shortcake-notary --apple-id YOUR_APPLE_ID --team-id YOUR_TEAM_ID
   ```

Then bump `MARKETING_VERSION` in `Config/Shortcake.xcconfig` and run
`scripts/release.sh`.

## License

Copyright © 2026 dwc-s.

Shortcake is free software: you can redistribute it and/or modify it under the
terms of the GNU General Public License as published by the Free Software
Foundation, either version 3 of the License, or (at your option) any later
version. It is distributed in the hope that it will be useful, but WITHOUT ANY
WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A
PARTICULAR PURPOSE. See [LICENSE](LICENSE) for details.
