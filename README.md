<img src="docs/icon.png" width="96" alt="SayFeather icon: a feather made of sound-wave bars">

# SayFeather

**Dictation, light as a feather.** Hold a key, talk, let go. Your words land wherever your cursor is.

SayFeather is a free, open-source voice-to-text app for Apple Silicon Macs. Speech recognition runs on your own machine, so you can use it for dictation and quick voice notes as an alternative to Wispr Flow. The whole thing is 42 MB, it works with the Wi-Fi off, and there's nothing to sign up for.

<img src="docs/window.png" width="480" alt="The SayFeather window: a record button, a shortcut key picker and past dictations">

## Why I made this

Wispr Flow is good, but unlimited dictation costs $15 a month, and everything you say goes to their servers. Then I came across [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR), a speech model that's only about 32 MB to download and surprisingly accurate. That seemed like enough to build a dictation app anyone could use for free, so here it is.

## How it stacks up

| | SayFeather | Wispr Flow |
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

<sub>I measured both apps on an M4 Mac on December 30, 2026 (Wispr Flow 1.6.1959) and took prices from their site that day. SayFeather has no connection to Wispr.</sub>

## Using it

Hold **Right Command (⌘)** and talk. Let go, and the text gets pasted.

For something longer, double-tap Right Command and put your hands down. Tap it once when you're done. You can keep typing or switch apps while it listens.

Right Command already taken? Open SayFeather from the microphone icon in your menu bar and pick Right Option or Fn. Your past dictations are in there too.

You don't have to say "comma" or "period". It handles punctuation, capitals and paragraphs, and it usually drops the ums. Whatever was on your clipboard gets put back afterwards.

## Installing it

I don't have a one-click download yet, so for now you'll need to build it. You need an Apple Silicon Mac on macOS 13 or newer, plus Apple's command line tools (`xcode-select --install`). Then:

```bash
git clone https://github.com/Venkatesh188/sayfeather.git
cd sayfeather
./setup.sh
./make-cert.sh
./build.sh
open SayFeather.app
```

`setup.sh` downloads the speech model and builds TinyASR. That's the only part that needs the internet. If you don't have Rust, it keeps a private copy in `vendor/`, and you can delete that folder once the app is built.

`make-cert.sh` is optional, but it'll save you some annoyance. Without it, macOS thinks every rebuild is a brand new app and asks for permission all over again.

The first time you open it, macOS asks for two things: the **microphone**, so it can hear you, and **Accessibility**, so it can notice the key and paste the text.

## What about Windows?

There's an early version, and I'll be straight with you: **it has never been run on a real PC**. It compiles, and the speech part works when I test it on my Mac. That's all I know so far.

It's basic. You hold **Right Ctrl** to dictate, and there's no window, history or long notes. If you have a Windows 10 or 11 machine and a few minutes, please try it and [tell me what happens](https://github.com/Venkatesh188/sayfeather/issues).

You build it from a Mac, after `./setup.sh`:

```bash
./windows/setup.sh
./windows/build.sh
```

`windows/setup.sh` uses the private Rust copy from `setup.sh`, which you only get if `cargo` isn't already on your PATH. Copy `windows/SayFeather-windows.zip` to the PC, extract everything, and run `SayFeather.exe`. It isn't signed, so Windows will probably grumble.

## Privacy

SayFeather doesn't connect to anything. You don't have to take my word for it: `./test.sh` blocks all network access and checks that dictation still works.

Audio is never saved. The text of your last 500 dictations stays on your Mac so you can find it again, in `~/Library/Application Support/SayFeather/history.json`. There's a Clear button in the window. Long notes are saved every 15 seconds while you talk, so a crash won't eat your meeting.

## How accurate is it?

TinyASR's published numbers for English are 7.8% of words wrong on one test (FLEURS) and 12.1% on a harder one (Common Voice 17). In practice, expect to fix a word here and there, especially names.

## What I want to do next

- A proper signed download, so nobody has to build anything
- Meeting notes that show who said what
- Better accuracy for people with accents, with the results published
- More languages, since TinyASR has [models for 75 of them](https://huggingface.co/TelegramMessenger/TinyASR/tree/main/models)

I'd love help with any of it. Testing on Windows is the most useful thing right now. After that, recordings of accented English you're happy to share.

## Poking around the code

The Mac app is three Swift files. To run the tests, or transcribe a file without opening the app:

```bash
./test.sh
./SayFeather.app/Contents/MacOS/SayFeather --transcribe recording.wav
```

Want another language? Swap `en-ru-uk.tzf` and its checksum in `setup.sh`, the file name in `build.sh` and `main.swift`, and the `"en"` code in `main.swift`. On Windows, change the same two names in `windows/src/engine.rs`.

## Common questions

**Is there a free, offline speech-to-text app for Mac?**
SayFeather is one. It's Apache 2.0 licensed, needs no account and transcribes on your Mac. You need internet once, to download the model and build the app.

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
