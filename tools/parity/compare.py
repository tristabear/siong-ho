"""Does the converted (Core ML) model give the same captions as the
original PyTorch one?

    venv311/bin/python tools/parity/compare.py <audio.wav> <text.txt> [--precision fp32|fp16]

Runs the repo's own transcribe.align_words() and chunker.chunk_transcript()
twice on the same audio and text - once exactly as the Python pipeline
does, once with only the model objects swapped for the Core ML conversions
- and reports every difference. All the surrounding logic (chunking, the
trellis search, CKIP's windowing and decoding) is the original code both
times, so a difference can only come from the conversion.

The audio must already be 16 kHz mono 16-bit WAV; it is read the same way
whisperx.load_audio() reads ffmpeg's output (int16 / 32768).

Writes the reference outputs to tools/parity/out/ for the Swift port's
tests to check against.
"""
import argparse
import gc
import json
import sys
import wave
from pathlib import Path

import coremltools as ct
import numpy as np
import torch

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO))

import whisperx  # noqa: E402

import chunker  # noqa: E402
import transcribe  # noqa: E402

BUILD = Path(__file__).parent / "build"
OUT = Path(__file__).parent / "out"


def load_wav(path: Path) -> np.ndarray:
    with wave.open(str(path), "rb") as w:
        assert w.getframerate() == 16000 and w.getnchannels() == 1 and w.getsampwidth() == 2, \
            "need 16 kHz mono 16-bit WAV"
        raw = w.readframes(w.getnframes())
    return np.frombuffer(raw, np.int16).flatten().astype(np.float32) / 32768.0


class CoreMLAlign:
    """Stands in for Wav2Vec2ForCTC: whisperx calls model(waveform).logits."""

    def __init__(self, path: Path):
        self.ml = ct.models.MLModel(str(path), compute_units=ct.ComputeUnit.CPU_ONLY)

    def __call__(self, waveform):
        out = self.ml.predict({"waveform": waveform.numpy().astype(np.float32)})
        return type("Out", (), {"logits": torch.from_numpy(np.asarray(out["logits"], dtype=np.float32))})


class CoreMLBert:
    """Stands in for a CKIP BertForTokenClassification inside its driver.
    The driver sends one padded batch; the Core ML model takes one row at a
    time, so rows are run separately and stacked back."""

    def __init__(self, path: Path, config):
        self.ml = ct.models.MLModel(str(path), compute_units=ct.ComputeUnit.CPU_ONLY)
        self.config = config

    def __call__(self, input_ids, attention_mask, return_dict=False):
        rows = []
        for ids, mask in zip(input_ids, attention_mask):
            out = self.ml.predict({
                "input_ids": ids.numpy().astype(np.int32)[None, :],
                "attention_mask": mask.numpy().astype(np.int32)[None, :],
            })
            rows.append(np.asarray(out["logits"], dtype=np.float32)[0])
        return (torch.from_numpy(np.stack(rows)),)


def align(audio: np.ndarray, text: str, model=None) -> list[dict]:
    transcribe._align_model_cache.clear()
    original_load = whisperx.load_audio
    whisperx.load_audio = lambda _path: audio
    try:
        if model is not None:
            transcribe._align_model_cache[None] = (model, _align_metadata())
        duration = len(audio) / 16000
        return transcribe.align_words("<in-memory>", text, duration, None)
    finally:
        whisperx.load_audio = original_load
        transcribe.release_align_model()
        gc.collect()


def _align_metadata() -> dict:
    vocab = json.loads((BUILD / "align-vocab.json").read_text(encoding="utf-8"))
    return {"language": "zh", "dictionary": {c.lower(): i for c, i in vocab.items()}, "type": "huggingface"}


def compare_words(ref: list[dict], got: list[dict]) -> dict:
    report = {"ref_count": len(ref), "got_count": len(got)}
    if [w["word"] for w in ref] != [w["word"] for w in got]:
        report["text_identical"] = False
        return report
    report["text_identical"] = True
    ds = np.array([abs(a["start"] - b["start"]) for a, b in zip(ref, got)] +
                  [abs(a["end"] - b["end"]) for a, b in zip(ref, got)])
    report["identical_timestamps"] = int((ds < 1e-9).sum())
    report["total_timestamps"] = int(len(ds))
    report["max_diff_seconds"] = float(ds.max()) if len(ds) else 0.0
    report["over_20ms"] = int((ds > 0.02).sum())
    report["over_100ms"] = int((ds > 0.1).sum())
    return report


def segments_view(segments: list[dict]) -> list[tuple]:
    return [(s["text"], s["pos"]) for s in segments]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("audio")
    parser.add_argument("text")
    parser.add_argument("--precision", choices=["fp32", "fp16"], default="fp32")
    args = parser.parse_args()

    audio = load_wav(Path(args.audio))
    text = Path(args.text).read_text(encoding="utf-8").strip()
    name = Path(args.audio).stem
    OUT.mkdir(exist_ok=True)
    report = {"audio": name, "precision": args.precision, "seconds": round(len(audio) / 16000, 2),
              "characters": len(text)}

    # 1. Alignment: original model, then the conversion.
    ref_words = align(audio, text)
    got_words = align(audio, text, CoreMLAlign(BUILD / f"align-{args.precision}.mlpackage"))
    report["align"] = compare_words(ref_words, got_words)

    ref_transcript = {"language": "zh", "text": text, "words": ref_words}
    got_transcript = {"language": "zh", "text": text, "words": got_words}

    # 2. CKIP on identical input: original drivers, then converted.
    ref_segments = chunker.segment_words(ref_transcript)
    ref_elements = chunker.chunk_transcript(ref_transcript)
    ws, pos = chunker._get_ws_driver(), chunker._get_pos_driver()
    ws.model = CoreMLBert(BUILD / f"ws-{args.precision}.mlpackage", ws.model.config)
    pos.model = CoreMLBert(BUILD / f"pos-{args.precision}.mlpackage", pos.model.config)
    got_segments = chunker.segment_words(ref_transcript)
    report["ckip"] = {
        "segments": len(ref_segments),
        "identical_words_and_tags": segments_view(ref_segments) == segments_view(got_segments),
        "differences": [
            {"index": i, "ref": a, "got": b}
            for i, (a, b) in enumerate(zip(segments_view(ref_segments), segments_view(got_segments)))
            if a != b
        ][:20],
    }

    # 3. The whole chain on converted models vs the whole chain on originals.
    got_elements = chunker.chunk_transcript(got_transcript)
    ref_lines = [l for el in ref_elements for l in el["lines"]]
    got_lines = [l for el in got_elements for l in el["lines"]]
    report["captions"] = {
        "elements": len(ref_elements),
        "identical_line_breaks": ref_lines == got_lines,
        "identical_start_end": [(e["start"], e["end"]) for e in ref_elements]
        == [(e["start"], e["end"]) for e in got_elements],
        "max_element_time_diff": max(
            (max(abs(a["start"] - b["start"]), abs(a["end"] - b["end"]))
             for a, b in zip(ref_elements, got_elements)), default=0.0),
    }

    (OUT / f"{name}.transcript.json").write_text(
        json.dumps(ref_transcript, ensure_ascii=False, indent=1), encoding="utf-8")
    (OUT / f"{name}.elements.json").write_text(
        json.dumps(ref_elements, ensure_ascii=False, indent=1), encoding="utf-8")
    (OUT / f"{name}.segments.json").write_text(
        json.dumps([{"text": s["text"], "pos": s["pos"]} for s in ref_segments], ensure_ascii=False, indent=1),
        encoding="utf-8")
    (OUT / f"{name}.report-{args.precision}.json").write_text(
        json.dumps(report, ensure_ascii=False, indent=1), encoding="utf-8")
    print(json.dumps(report, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
