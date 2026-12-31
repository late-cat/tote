<p align="center"><img src="docs/icon.png" width="128" alt="Tote icon"></p>
<h1 align="center">Tote</h1>
<p align="center">Private, offline dictation for the Mac.<br>Press F5, talk, and your words appear where you type.</p>

- **Live:** words appear in the text box while you speak, and are corrected as you go
- **Private:** everything runs on the Mac, with no account, limits or network
- **Three languages:** English, Hindi and Bengali
- **Learns:** fix a misheard word once, while dictating or just after, and Tote remembers it

Speech recognition is [tinyasr](https://github.com/dkaraush/tinyasr) (Apache-2.0).

## Install

Needs an Apple silicon Mac with macOS 14 or later, the Xcode command line tools and [Rust](https://rustup.rs).

```
./build.sh --install
open /Applications/Tote.app
```

The first build downloads the engine and its models (about 110 MB). macOS then asks for the microphone, and for permission to type into each app the first time Tote is used there. Choose only the apps you dictate in; Tote does not need control of the whole Mac.

## Use

Opening Tote shows its settings. Close the window and it keeps running in the menu bar.

| Action | Result |
|---|---|
| F5, or ⌃⌥D | Start; press again to finish |
| Click the bar | Finish |
| ✕ | Stop at once; words already typed stay |
| Esc | Cancel and take back what was typed |
| "Scratch that" | Remove the last sentence (English) |
| "New line", "new paragraph" | Break the line (English) |

- Words go to the box where you started, even if you switch to another app.
- Edit the text while dictating: Tote waits, then carries on at the end.
- Fix a misheard word by hand and Tote remembers it. It notices fixes in the same text box while you dictate and for up to 90 seconds after. When you finish, the language model built into macOS 26 and later (if Apple Intelligence is on) decides from the sentence which of the two words was meant. See *Words Tote learned…* in the menu.
- In an app Tote may not type into, the words appear in the bar with a Copy button.
- Hindi and Bengali appear a sentence at a time. *Detect automatically* types only at the end.

## Sharing the app

`Tote.app` is self-contained: it needs neither this folder nor Rust. Send it as a zip:

```
ditto -c -k --keepParent /Applications/Tote.app Tote.zip
```

It is not notarized by Apple, so the first launch on another Mac is blocked. Open it once, then choose *Open Anyway* in System Settings → Privacy & Security.

## If something goes wrong

- **The words only appear in the bar:** allow the app under System Settings → Privacy & Security → *System & App Protection Override* (*Accessibility* before macOS 27.3) → Tote → *Choose Apps*.
- **It worked until a rebuild:** the build is signed ad hoc, so macOS may treat each one as a new app. Remove Tote from that list and allow it again.
- **F5 does nothing:** use ⌃⌥D, and check that *Use the mic (F5) key* is on in the menu.
- **Anything else:** `~/Library/Logs/Tote.log` says which way of inserting text worked in each app.

## Privacy

Audio is never saved or sent. Recent dictations are kept in memory until Tote quits. Learned words and your own word list are text files in `~/Library/Application Support/Tote`. The log, `~/Library/Logs/Tote.log`, records what happened but never what was said.

## How it works

| File | Purpose |
|---|---|
| `Sources/App.swift` | Menu, keys, and the course of a dictation |
| `Sources/Engine.swift` | tinyasr: live text, then a more accurate pass over the whole recording |
| `Sources/Audio.swift` | Microphone and audio files as 16 kHz mono |
| `Sources/Typer.swift` | Types live text, corrects it, waits while the user edits; spoken commands |
| `Sources/System.swift` | The F5 key, permissions, the focused text box, the clipboard |
| `Sources/Corrections.swift`, `Chooser.swift` | Learned words, and choosing between them |
| `Sources/Bar.swift` | The floating bar |
| `Sources/Window.swift` | The settings window |

`./build.sh` builds `dist/Tote.app`, and `./test.sh` runs the tests. To try recognition alone:

```
/Applications/Tote.app/Contents/MacOS/Tote --test recording.wav en
```

## Credits

- [tinyasr](https://github.com/dkaraush/tinyasr) and its models, Apache-2.0
- [Silero VAD](https://github.com/snakers4/silero-vad), MIT, included with tinyasr
