# TAOS Dictate (iOS)

Native iPhone app for TAOS Dictate + Decoder. See `CLAUDE.md` for scope and rules.
All speech/AI work happens on `https://taoslite.com/api/dictate`. The app only records, uploads and shows results.

## Build

```sh
brew install xcodegen      # once
xcodegen generate          # after changing project.yml or adding/removing files
open TaosDictate.xcodeproj
```

- Targets: `TaosDictate` (app, `com.taoslite.dictate`) and `TaosKeyboard` (keyboard extension, `com.taoslite.dictate.keyboard`), sharing App Group `group.com.taoslite.dictate`.
- **Team, bundle ID, App Group, backend URL** live in `Config/Base.xcconfig`: team `5T5U7YF7HP` (Tom's paid membership), `com.taoslite.dictate` (+ `.keyboard`, `.mac`), `group.com.taoslite.dictate`, production backend. To test against a preview backend on one Mac, put an override in `Config/Local.xcconfig` (gitignored, wins), e.g. `TAOS_DICTATE_URL = https:/$()/<preview-host>/api/dictate`, then `xcodegen generate`.
- Simulator layout check without signing in: run with the launch argument `-uiPreview` (DEBUG builds only).
- Mic self-test (DEBUG): launch with `-micSelfTest`; it records 2 s and prints `[taos-mic] …` to the console.

## Layout

| path | what |
|---|---|
| `App/Services/DictateAPI.swift` | the API contract: speak, chunked speak, re-style, decode, error mapping, retry rules |
| `App/Services/ChunkedRecorder.swift` | AAC 32 kbps mono, 4.5-min chunks, 10:00 hard stop, stops on interruption |
| `App/Services/SpeakModel.swift` | Speak flow: uploads earlier chunks while still recording, sends `prior` with the last |
| `App/Services/AuthManager.swift` | Supabase email-code sign-in, Keychain session, refresh on 401 |
| `App/Views/` | Sign-in, Speak, Decoder, Settings |
| `Keyboard/KeyboardViewController.swift` | mic, style and translate pills, typing keys; records and sends dictations itself, with the app as fallback |
| `Keyboard/WebMic.swift` | recording inside the keyboard, through a hidden web view |
| `Shared/` | config, App Group store, en/es strings (Spanish marked *pendiente de revisión por Liz*) |

## Keyboard & Full Access

The keyboard sets `RequestsOpenAccess = true`. Apple's custom keyboard guide lists the shared container with the containing app as available only with open access. Without it there is no mic, network or last dictation; the keyboard says so on screen and the typing keys still work. What is typed is never sent anywhere.

**The mic.** Keyboards get no microphone of their own. Since November 2026 several dictation keyboards record through a hidden web view (`getUserMedia`; WebKit's own process captures). `WebMic` does that, up to 2 minutes, and the keyboard uploads the recording with the same API client as the app. It uses public API only, but Apple could close it or object in review, so when it can't record the mic opens the app instead (`KeyboardSession`). The sign-in is kept in the App Group's Keychain so both can use it. An unfinished dictation stays in the App Group for up to an hour and the keyboard offers to insert it.

When it has to, the mic opens the app by walking the responder chain to `UIApplication` and calling the public `open(_:options:)`. Keyboards have no supported API for this. If iOS blocks it, the keyboard tells the user to open the app themselves.

## Mac: hold to talk (TaosMac target)

A menu bar app. Hold **Right Option**, talk, let go, and the text is typed where the cursor is. It uses the same TAOS account, styles, Our words and dialects as the phone.

- **Build:** `xcodebuild -scheme TaosMac -destination 'platform=macOS,arch=arm64' -derivedDataPath build build`
- **Install:** copy `build/Build/Products/Debug/TaosMac.app` to `/Applications/TAOS.app`. A fixed location keeps the permissions.
- **Permissions, asked once:**
  - Microphone, on the first hold.
  - Accessibility, from the menu item "Allow TAOS to type for you…". Accessibility lets TAOS see the key from any app and press ⌘V.
- **Cancelling:** pressing any other key while holding Right Option cancels, so ⌥-shortcuts still work.
- **Not sandboxed**, because pasting into other apps needs Accessibility. No App Group: the Mac keeps its own settings.
