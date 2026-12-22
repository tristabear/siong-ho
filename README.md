# 上好 siōng-hó

精準上好台灣華語字幕。為台灣華語影片做的 iPhone 字幕工具：選影片、校對、匯出 SRT。

An iPhone app that makes accurate subtitles for Taiwanese Mandarin videos.
Pick a finished video, proofread the captions, and export a standard SRT file
for your video editor.

<p>
  <img src="docs/images/welcome.png" width="240" alt="Welcome screen">
  <img src="docs/images/editor.png" width="240" alt="Caption editor">
  <img src="docs/images/home.png" width="240" alt="Home screen with projects">
</p>

## What it does

- **Times every character to the audio**, instead of spreading a sentence
  evenly across its length.
- **Breaks lines where the language does.** Word segmentation and
  part-of-speech tags keep words whole and avoid awkward breaks.
- **Keeps timing intact while you edit.** Splitting, merging and retyping
  never shift the characters you didn't touch.
- **Learns your vocabulary.** A glossary corrects names and terms
  automatically.

## Privacy

There is no account and no developer server. Video never leaves the phone.
Only the audio is sent, directly from the phone to OpenAI, using your own
OpenAI API key. The key is kept in the iOS Keychain; projects and the
glossary are stored on the phone.

## How it works

```
video -> audio -> text (OpenAI) -> timing -> glossary -> line breaks -> edit -> .srt
```

Everything except transcription runs on the phone, using three open models
converted to Core ML without retraining. The app downloads them once (about
1.6 GB) from [Hugging Face](https://huggingface.co/tristabear/siong-ho).

Line breaks are chosen for the whole transcript at once, by lowest total
cost, rather than by filling each line to its limit. Filling lines greedily
is what produces breaks like `無法 | 解決`. The cost weighs grammar, line
length, pauses and the ends of clauses.

[DECISIONS.md](DECISIONS.md) records the principles behind the design.

## What's in this repo

| Path | What |
| --- | --- |
| [`ios/`](ios/) | The app, its Swift package and tests. Start with [ios/README.md](ios/README.md). |
| `transcribe.py`, `chunker.py`, `glossary.py`, `pipeline.py` | The original Python pipeline. It is the reference the Swift version is tested against, and it still runs on its own. |
| [`tools/parity/`](tools/parity/) | Converts the models to Core ML and compares the results with the Python pipeline. |

The project began as a web app, which has been retired. Its code is in the
history, up to commit `d33b3ff`.

## Building the app

You need a Mac with Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).
The app needs iOS 18 or later.

```bash
cd ios
xcodegen generate
open SiongHo.xcodeproj
```

To run it on your own iPhone, set your own team under Signing & Capabilities.

## Running the Python pipeline

Requires Python 3.12 or earlier and ffmpeg. The notes in
[requirements.txt](requirements.txt) explain the version pins.

```bash
python3.11 -m venv venv && source venv/bin/activate
grep -v '^whisperx' requirements.txt > /tmp/requirements-base.txt
pip install -r /tmp/requirements-base.txt
pip install --no-deps whisperx==3.8.6
export OPENAI_API_KEY=your-key
python pipeline.py video.mp4 --out elements.json
```

## Credits

- Timing: [wav2vec2-large-xlsr-53-chinese-zh-cn](https://huggingface.co/jonatasgrosman/wav2vec2-large-xlsr-53-chinese-zh-cn)
  by Jonatas Grosman (Apache-2.0), with alignment ported from
  [WhisperX](https://github.com/m-bain/whisperX).
- Word segmentation and part-of-speech tags:
  [CKIP Transformers](https://github.com/ckiplab/ckip-transformers) by
  CKIP Lab, Academia Sinica (GPL-3.0).

Designed by Trista Bear and built with [Claude Code](https://claude.com/claude-code).
