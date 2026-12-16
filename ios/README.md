# 上好 for iPhone

The caption tool as an iPhone app: pick a video, get Traditional Chinese
captions with per-character timing, edit them, export SRT. Everything but
transcription runs on the phone; transcription uses the user's own OpenAI
key, sent straight from the phone. No login, no server. See
[DECISIONS.md](../DECISIONS.md) #9.

## Layout

| Path | What |
| --- | --- |
| `Packages/SiongHoCore` | Everything testable without a phone: the Swift port of `transcribe.py`'s alignment chunking, WhisperX's CTC search, CKIP's windowing, `chunker.py`, `glossary.py`, the web editor's timing-preserving edits and SRT export; Core ML model wrappers; audio extraction; the OpenAI call; on-device storage. |
| `App` | The SwiftUI app. |
| `project.yml` | XcodeGen project (`xcodegen generate`). |
| `scripts/make_icon.swift` | Draws the 1024 px app icon. |
| `../tools/parity` | Model conversion and the Python-vs-Core ML comparison. |

## Models

The three models are the ones the Python pipeline uses, converted to Core
ML unchanged:

```bash
venv311/bin/python tools/parity/convert_models.py align --precision fp32
venv311/bin/python tools/parity/convert_models.py ws --precision fp16
venv311/bin/python tools/parity/convert_models.py pos --precision fp16
```

`tools/parity/compare.py <wav> <text>` runs the repo's own Python
pipeline twice on the same input - original models, then converted - and
reports every difference. On the test recordings the full-precision
alignment model matched to the millisecond and both CKIP models matched
exactly in 16-bit.

The app downloads the models once after install (about 1.6 GB); see
`App/Support/ModelStore.swift`. **Where they are hosted is not decided
yet** - `ModelStore.manifestURL` is a placeholder.

## Tests

```bash
cd ios/Packages/SiongHoCore
swift test                                   # logic, against Python/TS answers
SIONGHO_MODELS=tools/parity/build/app-mixed swift test --filter EndToEnd   # whole chain with Core ML
```

`tools/parity/make_fixtures.py` regenerates the reference answers.

## Running in the simulator without an OpenAI key

Debug builds accept `SIONGHO_MODELS_DIR` (compiled models on this Mac),
`SIONGHO_TEST_VIDEO` and `SIONGHO_TEST_TRANSCRIPT` (text used in place of
OpenAI's reply), e.g.

```bash
SIMCTL_CHILD_SIONGHO_MODELS_DIR=$PWD/tools/parity/build/app-mixed \
SIMCTL_CHILD_SIONGHO_TEST_VIDEO=$PWD/tools/parity/fixtures/tts_meijia.wav \
SIMCTL_CHILD_SIONGHO_TEST_TRANSCRIPT=$PWD/tools/parity/fixtures/tts_script.txt \
xcrun simctl launch booted app.siongho.captions
```

## Models

The app downloads its models from
[huggingface.co/tristabear/siong-ho](https://huggingface.co/tristabear/siong-ho)
(`v1/manifest.json` lists every file with its SHA-256). The model card
credits the original models and carries their licences (GPL-3.0 for CKIP,
Apache-2.0 for the alignment model). Both run on the CPU: on an iPhone the
GPU stalled on alignment and the Neural Engine got the app killed.

## Testing on an iPhone

Install a Debug build with `xcrun devicectl device install app`. To test the
first-run download, launch it with `SIONGHO_REDOWNLOAD=1`:

```bash
xcrun devicectl device process launch --console --device <id> \
  --environment-variables '{"SIONGHO_REDOWNLOAD":"1"}' app.siongho.captions
```

Do not copy models into the app with `devicectl device copy to`: everything
it creates is owned by the system, and the app can then neither replace nor
delete it (only uninstalling clears it).
