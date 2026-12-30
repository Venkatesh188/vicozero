# Roadmap

Where SayFeather is going. These are plans, not promises, and there are no dates yet.

Two rules apply to all of it. Audio and text stay on your computer. The basic app stays small, so anything heavy is an optional download.

## Now: make it easy to try and to measure

- A signed, notarized Mac download, so nobody has to build from source
- Windows tested on real PCs
- A shared accuracy test: consented recordings, including accented English, scored with `scripts/wer.py`

## Next: better notes

- Titles, lists and action items from a long note. This is a text step after speech recognition, so changing the speech model won't do it. Start with simple rules, then try a small local language model as an optional extra
- A personal word list for names and technical terms
- Export notes to Markdown

## Then: who said what

Speaker labels ("Speaker 1", "Speaker 2") for meeting notes. Candidates:

| Model | Speakers | License on its model card |
|---|---|---|
| [Nemotron 3 Diarization](https://huggingface.co/nvidia/nemotron-3-diarization) | up to 8 | OpenMDW 1.1 |
| [Streaming Sortformer v2](https://huggingface.co/nvidia/diar_streaming_sortformer_4spk-v2) | up to 4 | CC BY 4.0 |

Things to work out first: a Core ML or native version that runs well on a Mac, download size, and recording the other side of a call (today the app hears only your microphone). Putting real names to voices is a separate, later question, because it means storing voice profiles.

## Better accuracy

1. **Fine-tune the model we already use.** TinyASR publishes [float32 checkpoints and training recipes](https://huggingface.co/TelegramMessenger/TinyASR/tree/main/train). Fine-tune on accented English, quantize back to INT4, and keep the change only if it beats the current model on the shared test
2. **Offer NVIDIA Parakeet as an optional "high accuracy" model.** [Parakeet TDT 0.6B v2](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2) is English, CC BY 4.0. A [Core ML conversion](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml) exists, but its main files come to roughly 460 MB, against 42 MB for the whole app today. [FluidAudio](https://github.com/FluidInference/FluidAudio), the usual Swift library for it, needs macOS 14, and we support 13
3. **Compare honestly.** Publish error rate, speed, memory and download size for each model on the same recordings, before claiming anything about paid apps

## Later

- More languages (TinyASR has models for 75)

Want to take one on? Open an issue first so two people don't build the same thing. See [CONTRIBUTING.md](CONTRIBUTING.md).
