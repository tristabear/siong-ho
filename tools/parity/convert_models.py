"""Convert the pipeline's three models to Core ML, unchanged.

    venv311/bin/python tools/parity/convert_models.py align|ws|pos [--precision fp32|fp16]

Writes tools/parity/build/<name>-<precision>.mlpackage plus the vocabulary
files the iOS app needs to reproduce the Python preprocessing exactly:

  align: jonatasgrosman/wav2vec2-large-xlsr-53-chinese-zh-cn (transcribe.py's
         DEFAULT_ALIGN_MODEL). Input: raw 16 kHz mono waveform, exactly what
         whisperx.align() feeds it (no normalisation). Output: CTC logits.
  ws:    ckiplab/bert-base-chinese-ws  (chunker.py's CkipWordSegmenter)
  pos:   ckiplab/bert-base-chinese-pos (chunker.py's CkipPosTagger)

Each model is converted from the same Hugging Face weights the Python
pipeline downloads; nothing is retrained or swapped.
"""
import argparse
import json
from pathlib import Path

import coremltools as ct
import numpy as np
import torch
from transformers import (
    AutoModelForTokenClassification,
    BertTokenizerFast,
    Wav2Vec2ForCTC,
    Wav2Vec2Processor,
)

BUILD = Path(__file__).parent / "build"

ALIGN_MODEL = "jonatasgrosman/wav2vec2-large-xlsr-53-chinese-zh-cn"
CKIP_MODELS = {"ws": "ckiplab/bert-base-chinese-ws", "pos": "ckiplab/bert-base-chinese-pos"}

SAMPLE_RATE = 16000
# transcribe.py aligns chunks of at most 45 s plus 5 s of overlap each side.
MAX_ALIGN_SECONDS = 60
# whisperx pads anything shorter than this before running the model.
MIN_ALIGN_SAMPLES = 400
# CKIP: 510 characters + [CLS] + [SEP].
MAX_BERT_TOKENS = 512


class _LogitsOnly(torch.nn.Module):
    def __init__(self, model):
        super().__init__()
        self.model = model

    def forward(self, *args):
        return self.model(*args, return_dict=False)[0]


def convert_align(precision: str) -> None:
    processor = Wav2Vec2Processor.from_pretrained(ALIGN_MODEL)
    model = Wav2Vec2ForCTC.from_pretrained(ALIGN_MODEL, attn_implementation="eager").eval()
    wrapped = _LogitsOnly(model).eval()

    example = torch.zeros(1, SAMPLE_RATE * 5)
    with torch.no_grad():
        traced = torch.jit.trace(wrapped, example, strict=False)

    mlmodel = ct.convert(
        traced,
        inputs=[ct.TensorType(
            name="waveform",
            shape=(1, ct.RangeDim(MIN_ALIGN_SAMPLES, SAMPLE_RATE * MAX_ALIGN_SECONDS, default=SAMPLE_RATE * 5)),
            dtype=np.float32,
        )],
        outputs=[ct.TensorType(name="logits", dtype=np.float32)],
        compute_precision=ct.precision.FLOAT16 if precision == "fp16" else ct.precision.FLOAT32,
        minimum_deployment_target=ct.target.iOS18,
        convert_to="mlprogram",
    )
    mlmodel.short_description = f"{ALIGN_MODEL} (CTC logits), converted unchanged"
    out = BUILD / f"align-{precision}.mlpackage"
    mlmodel.save(str(out))

    vocab = processor.tokenizer.get_vocab()
    (BUILD / "align-vocab.json").write_text(json.dumps(vocab, ensure_ascii=False, indent=1), encoding="utf-8")
    print(f"saved {out} ({len(vocab)} vocab entries)")


def convert_ckip(name: str, precision: str) -> None:
    model_name = CKIP_MODELS[name]
    model = AutoModelForTokenClassification.from_pretrained(model_name).eval()
    tokenizer = BertTokenizerFast.from_pretrained(model_name)
    wrapped = _LogitsOnly(model).eval()

    ids = torch.ones(1, 16, dtype=torch.int32)
    mask = torch.ones(1, 16, dtype=torch.int32)
    with torch.no_grad():
        traced = torch.jit.trace(wrapped, (ids, mask), strict=False)

    seq = ct.RangeDim(3, MAX_BERT_TOKENS, default=16)
    mlmodel = ct.convert(
        traced,
        inputs=[
            ct.TensorType(name="input_ids", shape=(1, seq), dtype=np.int32),
            ct.TensorType(name="attention_mask", shape=(1, seq), dtype=np.int32),
        ],
        outputs=[ct.TensorType(name="logits", dtype=np.float32)],
        compute_precision=ct.precision.FLOAT16 if precision == "fp16" else ct.precision.FLOAT32,
        minimum_deployment_target=ct.target.iOS18,
        convert_to="mlprogram",
    )
    mlmodel.short_description = f"{model_name} (token logits), converted unchanged"
    out = BUILD / f"{name}-{precision}.mlpackage"
    mlmodel.save(str(out))

    meta = {
        "model": model_name,
        "cls_token_id": tokenizer.cls_token_id,
        "sep_token_id": tokenizer.sep_token_id,
        "pad_token_id": tokenizer.pad_token_id,
        "unk_token_id": tokenizer.unk_token_id,
        "model_max_length": tokenizer.model_max_length,
        "id2label": {int(k): v for k, v in model.config.id2label.items()},
    }
    (BUILD / f"{name}-meta.json").write_text(json.dumps(meta, ensure_ascii=False, indent=1), encoding="utf-8")
    # BERT's vocab.txt: one token per line, line number = id. Shared by ws/pos.
    vocab = tokenizer.get_vocab()
    by_id = sorted(vocab.items(), key=lambda kv: kv[1])
    assert [i for _, i in by_id] == list(range(len(by_id)))
    (BUILD / "ckip-vocab.txt").write_text("\n".join(t for t, _ in by_id) + "\n", encoding="utf-8")
    print(f"saved {out}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("which", choices=["align", "ws", "pos"])
    parser.add_argument("--precision", choices=["fp32", "fp16"], default="fp32")
    args = parser.parse_args()
    BUILD.mkdir(parents=True, exist_ok=True)
    if args.which == "align":
        convert_align(args.precision)
    else:
        convert_ckip(args.which, args.precision)
