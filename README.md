# TextMacro

A menu bar app for macOS 26 that expands typed abbreviations and runs keyboard
shortcuts that insert saved text, in every app.

## Using it

- **Abbreviations** fire when you finish the word: type `btwn` then Space, Tab,
  Return or punctuation, and it becomes `between`. They only match whole words, so
  `btwn` inside a longer word never fires. Abbreviations that start with a symbol
  (like `;sig`) fire anywhere.
- **Capitals carry over**: `btwn` → between, `Btwn` → Between, `BTWN` → BETWEEN.
- **Undo**: press Delete right after an expansion to get back what you typed.
- **Shortcuts**: give a macro a key combo (it must use ⌘, ⌥ or ⌃) to insert it anywhere.
- **Quick search**: press ⌥Space (changeable in Settings), type part of a macro's
  name, press Return.
- **Pause** everything from the menu bar icon. **Blocked apps** (Settings) switch
  macros off while those apps are in front.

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

### Good to know

- macOS asks once for **Accessibility** permission (System Settings › Privacy &
  Security › Accessibility). Without it TextMacro can't see typing or type for you.
- Text is inserted by pasting; your clipboard is put back half a second later.
- Nothing fires in password fields: macOS hides typing there from every app.
- Macros and settings live in `~/Library/Application Support/TextMacro/`.
  Settings › Backup exports and imports them.

## Building

Open `TextMacro.xcodeproj` in Xcode and press Run, or:

```sh
xcodebuild -project TextMacro.xcodeproj -scheme TextMacro -configuration Release -derivedDataPath build build
ditto build/Build/Products/Release/TextMacro.app /Applications/TextMacro.app
```

The app is signed with an Apple Development certificate (team `S3927GF9R8`).
Keeping the same signature means macOS remembers the Accessibility permission
across rebuilds; if the certificate changes, grant the permission again.

## Code map

- `Model/` – macros, settings, saving (`MacroStore`), abbreviation matching and fill-ins (pure logic).
- `System/` – the keyboard watcher (event tap), global shortcuts (Carbon hot keys),
  pasting and key sending, permission checks.
- `MacroRunner.swift` – runs one macro at a time: fill-ins, prompts, insertion, undo.
- `Panels/` – the quick-search and fill-in popups (they take keyboard focus without
  pulling you out of the app you were typing in).
- `Views/` – the editor and settings windows.
