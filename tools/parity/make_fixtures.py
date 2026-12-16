"""Reference answers from the original Python code, for the Swift port's
tests (ios/Packages/SiongHoCore/Tests/SiongHoCoreTests/Fixtures/).

    venv311/bin/python tools/parity/make_fixtures.py

Needs no models: it exercises the pure logic - glossary.apply_glossary,
transcribe._build_align_chunks, whisperx's trellis/backtrack/merge_repeats
on random emissions, and chunker's line breaking on the CKIP output
compare.py saved.
"""
import json
import random
import sys
from pathlib import Path

import numpy as np
import torch

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO))

from whisperx.alignment import backtrack, get_trellis, merge_repeats  # noqa: E402

import chunker  # noqa: E402
import glossary  # noqa: E402
import transcribe  # noqa: E402

FIXTURES = REPO / "ios/Packages/SiongHoCore/Tests/SiongHoCoreTests/Fixtures"
PARITY_OUT = Path(__file__).parent / "out"


def glossary_cases():
    words = [{"word": c, "start": round(i * 0.21, 3), "end": round(i * 0.21 + 0.2, 3)}
             for i, c in enumerate("今天督發局說都發局的AI計畫在台北市督發局開會")]
    text = "".join(w["word"] for w in words)
    cases = []
    for g in [
        {"督發局": "都發局"},
        {"督發局": "都市發展局", "AI": "人工智慧"},
        {"台北": "臺北", "台北市": "臺北市"},
        {"都發局": "都發局"},
        {"今天": "今日", "天督": "X"},
    ]:
        t = glossary.apply_glossary({"language": "zh", "text": text, "words": words}, g)
        cases.append({"glossary": [[k, v] for k, v in g.items()], "words": words, "text": text, "expected": t})
    prompts = [
        {"glossary": [], "expected": transcribe.build_initial_prompt({})},
        {"glossary": [["督發局", "都發局"], ["北市", "臺北市"], ["a", "都發局"]],
         "expected": transcribe.build_initial_prompt({"督發局": "都發局", "北市": "臺北市", "a": "都發局"})},
        {"glossary": [[f"w{i}", f"詞{i:03d}"] for i in range(40)],
         "expected": transcribe.build_initial_prompt({f"w{i}": f"詞{i:03d}" for i in range(40)})},
    ]
    return {"apply": cases, "prompt": prompts}


def align_plan_cases():
    rng = random.Random(7)
    alphabet = "今天我們要聊的是怎麼用手機做字幕很多人覺得麻煩，。！？ AI2024\n"
    cases = []
    for n, duration in [(10, 3.0), (200, 44.9), (200, 45.0), (300, 45.1), (900, 200.0), (2500, 610.5), (37, 99.0)]:
        text = "".join(rng.choice(alphabet) for _ in range(n))
        chunks = transcribe._build_align_chunks(text, duration)
        cases.append({"text": text, "duration": duration, "chunks": chunks})
    return cases


def trellis_cases():
    rng = np.random.default_rng(3)
    cases = []
    for frames, vocab, n_tokens, blank in [(40, 8, 5, 0), (120, 30, 20, 0), (60, 12, 30, 3), (9, 6, 12, 0), (300, 50, 70, 0)]:
        logits = rng.normal(0, 3, size=(frames, vocab)).astype(np.float32)
        emission = torch.log_softmax(torch.from_numpy(logits), dim=-1)
        tokens = [int(t) for t in rng.integers(0, vocab, size=n_tokens) if t != blank] or [1]
        trellis = get_trellis(emission, tokens, blank)
        path = backtrack(trellis, emission, tokens, blank)
        segments = None if path is None else [[s.start, s.end] for s in merge_repeats(path, [str(t) for t in tokens])]
        cases.append({"logits": logits.tolist(), "tokens": tokens, "blank": blank,
                      "trellis_last_row": [v if np.isfinite(v) else str(v) for v in trellis[-1].tolist()], "segments": segments})
    return cases


def chunker_cases():
    cases = []
    for transcript_path in sorted(PARITY_OUT.glob("*.transcript.json")):
        name = transcript_path.name.removesuffix(".transcript.json")
        transcript = json.loads(transcript_path.read_text(encoding="utf-8"))
        segments = json.loads((PARITY_OUT / f"{name}.segments.json").read_text(encoding="utf-8"))
        words = [s["text"] for s in segments]
        tags = [s["pos"] for s in segments]

        class FakeWS:
            def __call__(self, texts):
                return [words]

        class FakePOS:
            def __call__(self, sents, use_delim=False):
                return [tags]

        chunker._ws_driver, chunker._pos_driver = FakeWS(), FakePOS()
        for max_chars, lines_per, strategy, keep in [(6, 2, "phrase_and_timing", False), (12, 1, "phrase_and_timing", False),
                                                     (6, 2, "char_count", False), (8, 2, "phrase_and_timing", True)]:
            elements = chunker.chunk_transcript(transcript, max_chars, lines_per, strategy, keep)
            cases.append({"name": name, "transcript": transcript, "words": words, "tags": tags,
                          "max_chars": max_chars, "lines_per_element": lines_per, "strategy": strategy,
                          "keep_punctuation": keep, "elements": elements})
        chunker.release_drivers()
    return cases


if __name__ == "__main__":
    FIXTURES.mkdir(parents=True, exist_ok=True)
    for name, data in [("glossary", glossary_cases()), ("align_plan", align_plan_cases()),
                       ("trellis", trellis_cases()), ("chunker", chunker_cases())]:
        (FIXTURES / f"{name}.json").write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
        print(f"{name}: {len(data) if isinstance(data, list) else sum(map(len, data.values()))} cases")
