# Contributing to SayFeather

Thanks for helping. Testing, bug reports and docs count as much as code.

## Ways to help without writing code

- Run the Windows version on a real PC and report what happens
- Tell us which words it gets wrong, especially with your accent
- Fix anything in the docs that confused you

## Set up

You need an Apple Silicon Mac with macOS 13 or newer and Apple's command line tools.

```bash
git clone https://github.com/Venkatesh188/sayfeather.git
cd sayfeather
./setup.sh      # downloads the model, needs internet
./make-cert.sh  # optional, keeps macOS permissions between rebuilds
./build.sh
./test.sh       # runs with the network blocked
```

`build.sh` resets SayFeather's Accessibility permission when the app's signature changes, for example on your first build in a new folder. Allow it again in System Settings.

## Where things are

| File | What it does |
|---|---|
| `main.swift` | Speech recognition, microphone, overlay, pasting, command line |
| `Window.swift` | Main window and history |
| `TalkKey.swift` | Hold and double-tap logic |
| `windows/src/` | The Windows version, in Rust |
| `tests/main.swift` | Checks for history and the talk key |
| `scripts/wer.py` | Accuracy measurement |

## Rules

1. **Nothing leaves the computer.** No network calls, analytics or cloud fallbacks in the app
2. **Never save audio** without the user clearly choosing to
3. **Keep it small.** Say what a new dependency or model adds to the download. Large things must be optional
4. **Show numbers** for model or accuracy changes: error rate, speed, memory and size, before and after
5. **Check licenses** of any model, data or code you add, and update `NOTICE`. This includes moving the pinned TinyASR version
6. **Only share recordings you have the right to share.** Don't record other people without their permission, and don't paste private text into issues

## Sending a change

1. For anything bigger than a small fix, open an issue first
2. Fork, create a branch and keep the pull request to one thing
3. Run `./test.sh` and say what you tested, and on which Mac or PC
4. Explain what changes for the user

By contributing you agree that your work is licensed under Apache 2.0, the same as the project. Please follow the [code of conduct](CODE_OF_CONDUCT.md). I maintain this in my spare time, so a reply may take a few days.
