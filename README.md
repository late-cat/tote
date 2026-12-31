<p align="center"><img src="docs/icon.png" width="128" alt="Tote icon: a green parrot with a speech bubble"></p>
<h1 align="center">Tote</h1>
<p align="center"><b>Free, private, offline dictation for the Mac.</b><br>Press F5, talk, and your words appear where you type.</p>
<p align="center">
  <a href="https://github.com/late-cat/tote/releases/latest/download/Tote.zip"><img src="https://img.shields.io/badge/Download_for_Mac-Tote.zip-0a7a4f?style=for-the-badge&logo=apple&logoColor=white" height="40" alt="Download Tote for Mac"></a>
</p>
<p align="center">
  <a href="#install">How to install</a> · <a href="https://github.com/late-cat/tote/releases">All versions</a> · <a href="#build-it-yourself">Build it yourself</a>
</p>
<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-0a7a4f" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Apple%20silicon-required-0a7a4f" alt="Apple silicon required">
  <img src="https://img.shields.io/badge/works-offline-0a7a4f" alt="Works offline">
</p>

<p align="center"><img src="docs/demo.gif" width="760" alt="Press F5, talk while the words appear and correct themselves, then press F5 again to finish"></p>

- **Live:** words appear in the text box while you speak, and are corrected as you go.
- **Private:** speech is recognized on your Mac. No account, no word limit, no cloud.
- **Learns from you:** fix a misheard word once and Tote remembers it.
- **Tidy:** adds punctuation and removes "um" and "uh".
- **Three languages:** English, Hindi and Bengali.
- **Light:** does nothing until you press the key.

[Install](#install) · [Use](#use) · [Languages](#languages) · [Troubleshooting](#troubleshooting) · [Privacy](#privacy) · [How it works](#how-it-works) · [Models](#models) · [Credits](#credits)

## Install

You need a Mac with Apple silicon (M1 or later) and macOS 14 or later.

1. **[Download Tote.zip](https://github.com/late-cat/tote/releases/latest/download/Tote.zip)** (about 110 MB) and double-click it to unzip.
2. **Drag Tote** into your Applications folder.
3. **Open it.** macOS blocks the first launch, because Tote is not notarized by Apple. Close the message, go to System Settings → Privacy & Security, scroll down and choose *Open Anyway*. This is needed only once.
4. **Allow two things** when macOS asks:

| Permission | Why |
|---|---|
| Microphone | To hear you |
| Typing into an app (*Accessibility*) | To put the words in the text box. macOS 27.3 and later ask for each app separately, so allow only the ones you dictate in. |

The speech models are inside the app, so there is nothing else to download.

### Build it yourself

You need Apple's command line tools and Rust. Skip any you already have.

```sh
xcode-select --install
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh
```

Then open a new Terminal window, so it finds Rust, and run:

```sh
git clone https://github.com/late-cat/tote.git
cd tote
./build.sh --install
```

The first build downloads the speech engine and its models, about 110 MB. An app you build yourself is not blocked at the first launch.

## Use

1. Click in any text box.
2. Press **F5** (the microphone key) and talk. Tote keeps listening until you stop it.
3. Press **F5** again. Tote listens to the whole recording once more and corrects the text.

| To do this | Do that |
|---|---|
| Start or finish | F5, or ⌃⌥D |
| Finish with the mouse | Click the bar |
| Stop at once and keep the words | Click ✕ on the bar |
| Cancel and take the words back | Esc |
| Remove the last sentence | Say "scratch that" |
| Start a new line or paragraph | Say "new line" or "new paragraph" |

Spoken commands work in English. Pause before and after them, so Tote knows they are not part of the sentence.

You can switch to another app while talking: the words still go to the box where you started. You can also edit the text as you go. Tote waits, then carries on at the end.

### Teach it a word

<p align="center"><img src="docs/learn.gif" width="760" alt="Tote writes hot sapp, the user changes it to WhatsApp, and next time Tote writes WhatsApp"></p>

Replace the wrong word by hand, either while dictating or within 90 seconds after. Tote shows what it learned, with an *Undo* button.

Some mishearings are real words, such as "odd" for "word". On macOS 26 and later with Apple Intelligence turned on, Tote reads the sentence and picks the one that fits. Otherwise it uses the word you taught it.

Two lists in Tote's menu let you do more:

- **Words Tote learned…** shows every fix as `heard = meant`. Add, change or delete lines, then save.
- **My names and words…** holds up to about 30 unusual names, one per line, for Tote to expect.

### No text box?

<p align="center"><img src="docs/copy.gif" width="760" alt="With no text box selected, the words appear in the bar with a Copy button"></p>

If there is no text box, or Tote may not type into the app, the words appear in the bar with a *Copy* button. Recent dictations are also in the menu until you quit Tote.

### Settings

<p align="center"><img src="docs/settings.png" width="460" alt="Tote's settings: language, live typing, automatic stop, filler words, spoken commands, learning, the F5 key and opening at login"></p>

Open Tote from Applications to see its settings. Close the window and it keeps running in the menu bar. The same menu can transcribe an audio file to text.

## Languages

| Language | How the words appear |
|---|---|
| English | Word by word, corrected as you talk |
| Hindi, Bengali | A sentence at a time |
| Detect automatically | All at the end, once Tote knows which of the three it heard |

Choosing your language is more reliable than detecting it, and lets Tote type live.

## Troubleshooting

| Problem | What to do |
|---|---|
| The words only appear in the bar | Open System Settings → Privacy & Security → *System & App Protection Override* (called *Accessibility* before macOS 27.3) → Tote → *Choose Apps*, and allow the app. |
| It stopped typing after a rebuild | macOS may treat each build as a new app. Remove Tote from that list and allow it again. |
| macOS will not open Tote | Follow step 3 of [Install](#install). |
| F5 does nothing | Use ⌃⌥D, and check that *Use the mic (F5) key* is on. |
| "No sound came from the microphone" | Choose the right input in System Settings → Sound. |
| It keeps getting a word wrong | [Teach it the word](#teach-it-a-word). |
| Something else | `~/Library/Logs/Tote.log` shows what happened in each app. |

### Uninstall

Quit Tote and drag it from Applications to the Trash. Your learned words stay in `~/Library/Application Support/Tote`, in case you install it again. Delete that folder to remove them too.

## Privacy

- **Audio** is never saved or sent anywhere.
- **Your words** are kept in memory until you quit Tote: the last ten dictations, so you can copy them again.
- **The text box** you dictate in is read to place and correct the words, and for up to 90 seconds after to learn from your fixes.
- **On disk** are only your settings, your two word lists, and a log that never contains what you said.

## How it works

```mermaid
flowchart LR
  mic([Microphone]) --> live[Live recognition]
  live -->|while you talk| box[Your text box]
  mic --> rec[Whole recording]
  rec -->|after the second F5| final[Accurate pass]
  final --> fix[Learned words,<br>fillers, commands]
  fix --> box
  box -.->|words you fix| learned[(Learned words)]
  learned -.-> fix
```

1. **While you talk,** the engine turns audio into text in small steps and revises it as it hears more. Tote types the changes and deletes only what it typed itself.
2. **When you finish,** a slower and more accurate pass goes over the whole recording. If you edited the text meanwhile, Tote keeps your version instead.
3. **Learned words** are applied to both, and at the end each doubtful one is judged by its sentence.

Measured on an M4 Mac with macOS 27.3: no CPU use when idle, about 60 MB of memory after launch, and about 1 second for the final pass over 2 minutes of speech. While listening it uses part of one CPU core.

### Models

Everything runs on the CPU, and only the language in use is loaded.

| Model | Job | Size | From |
|---|---|---|---|
| `en-ru-uk` | English speech | 38 MB | tinyasr |
| `hi-mr-ur` | Hindi speech | 43 MB | tinyasr |
| `bn` | Bengali speech | 40 MB | tinyasr |
| `tinylid` | Detects the language; built on the Whisper tiny encoder | 4 MB | tinyasr |
| `tinypar` | Splits long text into paragraphs | 1 MB | tinyasr |
| Silero VAD | Tells speech from silence and noise | 2 MB | Silero Team |
| Apple's on-device model | Picks between a heard and a learned word | Part of macOS 26 and later | Apple |

The speech models are Zipformer networks compressed to 4 bits. These are the word error rates tinyasr [publishes](https://github.com/dkaraush/tinyasr#models) on the FLEURS test set, where lower is better:

| Language | tinyasr | Apple Speech | Apple Dictation |
|---|---|---|---|
| English | 7.8% | **7.4%** | 12.1% |
| Hindi | **10.4%** | 26.1% | 30.9% |
| Bengali | **14.4%** | 71.4% | not listed |

Results depend on your voice, accent and microphone.

## Development

| File | Purpose |
|---|---|
| `Sources/App.swift` | Menu, keys, and the course of a dictation |
| `Sources/Engine.swift` | The speech engine: live text and the accurate pass |
| `Sources/Audio.swift` | Microphone and audio files as 16 kHz mono |
| `Sources/Typer.swift` | Typing and correcting live text, waiting while the user edits, spoken commands |
| `Sources/System.swift` | The F5 key, permissions, the focused text box, the clipboard |
| `Sources/Corrections.swift`, `Chooser.swift` | Learned words, and choosing between them |
| `Sources/Bar.swift`, `Window.swift` | The floating bar and the settings window |

```sh
./build.sh    # builds dist/Tote.app
./test.sh     # tests typing, learning and commands; run ./build.sh once first
/Applications/Tote.app/Contents/MacOS/Tote --test recording.wav en    # recognition alone
```

Tote is written in Swift with AppKit and needs no Xcode project.

## Credits

Tote is made by [late-cat](https://github.com/late-cat) and stands on the work of others:

- **[tinyasr](https://github.com/dkaraush/tinyasr)** by dkaraush: the speech engine and its models (Apache-2.0)
- **[Silero VAD](https://github.com/snakers4/silero-vad)** by the Silero Team: speech detection (MIT)
- **[Whisper](https://github.com/openai/whisper)** by OpenAI: the basis of the language detector (MIT)
- **[YODAS v3](https://huggingface.co/datasets/espnet/yodas3)** by ESPnet: the main training data of the speech models (CC BY 3.0)

Their license texts are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Tote's own code has no open-source license yet.

The animations are drawn, not screen recordings. The text in the first one is what Tote's engine produced for a sample voice.
