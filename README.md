<img src="docs/icon.png" width="96" alt="VicoZero icon: a feather made of sound-wave bars">

# VicoZero

**Voice typing that stays on your Mac.** Hold a key, talk, let go. Your words land wherever your cursor is.

[Website](https://venkatesh188.github.io/vicozero/) · [Roadmap](ROADMAP.md) · [Contribute](CONTRIBUTING.md) · [Report a problem](https://github.com/Venkatesh188/vicozero/issues/new/choose)

VicoZero is a free, open-source voice-to-text app for Apple Silicon Macs. I use it for dictation and quick voice notes, and it can stand in for Wispr Flow if you mostly want to talk instead of type. Your Mac does the speech recognition itself. The whole thing is 42 MB, it works with the Wi-Fi off, and there's nothing to sign up for.

<img src="docs/window.png" width="480" alt="The VicoZero window: a record button, a shortcut key picker and past dictations">

VicoZero was first called SayFeather.

## Why I made this

Wispr Flow is good, but unlimited dictation costs $15 a month, and everything you say goes to their servers. Then I came across [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR), a speech model that's only about 32 MB to download and surprisingly accurate. That seemed like enough to build a dictation app anyone could use for free, so I built one.

## How it stacks up

| | VicoZero | Wispr Flow |
|---|---|---|
| Size on my Mac | **42 MB** | 623 MB |
| Where your voice goes | **Nowhere, it stays on your Mac** | [Their cloud](https://wisprflow.ai/data-controls) |
| Works offline | **Yes** | No |
| Price | **Free** | Free up to a weekly limit, then [$15 a month](https://wisprflow.ai/pricing) |
| Account | **None** | Required |
| Languages | English | **100+** |
| Cleans up your writing with AI | No | **Yes** |
| Teams and synced notes | No | **Yes** |

If you need those last three, stick with Wispr Flow. If you just want to talk instead of type, try this.

<sub>I measured both apps on an M4 Mac on December 30, 2026 (Wispr Flow 1.6.1959) and took prices from their site that day. VicoZero has no connection to Wispr.</sub>

## Using it

Hold **Right Command (⌘)** and talk. Let go, and the text gets pasted.

For something longer, double-tap Right Command and put your hands down. Tap it once when you're done. You can keep typing or switch apps while it listens.

Right Command already taken? Open VicoZero from the microphone icon in your menu bar and pick Right Option or Fn. Your past dictations are in there too.

You don't have to say "comma" or "period". It handles punctuation, capitals and paragraphs, and it usually drops the ums. Whatever was on your clipboard gets put back afterwards.

## Installing it

I don't have a one-click download yet, so for now you'll need to build it. You need an Apple Silicon Mac on macOS 13 or newer, plus Apple's command line tools (`xcode-select --install`). Then:

```bash
git clone https://github.com/Venkatesh188/vicozero.git
cd vicozero
./setup.sh
./make-cert.sh
./build.sh
open VicoZero.app
```

`setup.sh` downloads the speech model and builds TinyASR. That's the only part that needs the internet. If you don't have Rust, it keeps a private copy in `vendor/`, and you can delete that folder once the app is built.

`make-cert.sh` is optional, but it'll save you some annoyance. Without it, macOS thinks every rebuild is a brand new app and asks for permission all over again.

The first time you open it, macOS asks for two things: the **microphone**, so it can hear you, and **Accessibility**, so it can notice the key and paste the text.

## What about Windows?

There's an early version, and I'll be straight with you: **nobody has dictated into it on a real PC yet**. GitHub [tests it on a Windows machine](https://github.com/Venkatesh188/vicozero/actions/workflows/test.yml) whenever I change the code. It starts, turns a recording into text and notices when you hold the key. But that machine has no microphone, so speaking into it and pasting the text are still untested.

It's basic. You hold **Right Ctrl** to dictate, and there's no window, history or long notes. If you have a Windows 10 or 11 machine and a few minutes, please try it and [tell me what happens](https://github.com/Venkatesh188/vicozero/issues).

You build it from a Mac, after `./setup.sh`:

```bash
./windows/setup.sh
./windows/build.sh
```

`windows/setup.sh` uses the private Rust copy from `setup.sh`, which you only get if `cargo` isn't already on your PATH. Copy `windows/VicoZero-windows.zip` to the PC, extract everything, and run `VicoZero.exe`. It isn't signed, so Windows will probably grumble.

## Privacy

VicoZero doesn't connect to anything. You don't have to take my word for it: `./test.sh` blocks all network access and checks that dictation still works.

Audio is never saved. The text of your last 500 dictations stays on your Mac so you can find it again, in `~/Library/Application Support/VicoZero/history.json`. There's a Clear button in the window. Long notes are saved every 15 seconds while you talk, so a crash won't eat your meeting.

## How accurate is it?

TinyASR's published numbers for English are 7.8% of words wrong on one test (FLEURS) and 12.1% on a harder one (Common Voice 17). In practice, expect to fix a word here and there, especially names.

## Help build it

Next on my list: a signed download, speaker labels in notes, better accuracy for accented English, and tidier notes. The details are in the [roadmap](ROADMAP.md).

I'd love help. The most useful thing right now is testing on a real Windows PC. You don't need to write code for that. [CONTRIBUTING.md](CONTRIBUTING.md) has the rest, and the issues tagged [good first issue](https://github.com/Venkatesh188/vicozero/labels/good%20first%20issue) are a good place to start.

## Poking around the code

The Mac app is three Swift files. To run the tests, or transcribe a file without opening the app:

```bash
./test.sh
./VicoZero.app/Contents/MacOS/VicoZero --transcribe recording.wav
```

To measure accuracy on your own recordings, put `name.wav` and `name.txt` (what you said) in a folder and run `python3 scripts/wer.py that-folder`.

Want another language? Swap `en-ru-uk.tzf` and its checksum in `setup.sh`, the file name in `build.sh` and `main.swift`, and the `"en"` code in `main.swift`. On Windows, change the same two names in `windows/src/engine.rs`.

## Common questions

**Is there a free, offline speech-to-text app for Mac?**
VicoZero is one. It's Apache 2.0 licensed, needs no account and transcribes on your Mac. You need internet once, to download the model and build the app.

**Can I use it to take notes by voice?**
Yes. Double-tap the talk key, speak for as long as you like, then tap once to stop. Notes are saved in a searchable history. It doesn't label different speakers yet.

**Which speech-to-text model does it use?**
[TinyASR](https://huggingface.co/TelegramMessenger/TinyASR), with [Silero VAD](https://github.com/snakers4/silero-vad) to detect speech. It doesn't use Whisper.

**Does it send my voice anywhere?**
No. There's no server, and audio is never saved. See [Privacy](#privacy).

**Which languages and computers does it support?**
English, on Apple Silicon Macs with macOS 13 or newer. The Windows version is untested on real PCs.

## License

Apache 2.0, so do what you like with it. The speech recognition is [TinyASR](https://github.com/dkaraush/tinyasr), and the part that detects when you're talking is [Silero VAD](https://github.com/snakers4/silero-vad). Full credits are in [NOTICE](NOTICE).
