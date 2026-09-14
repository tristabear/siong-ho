"""Milestone 1/2: transcribe a video/audio file into a transcript JSON with
timestamped text units, ready for Milestone 3 (chunker.py).

Two-stage pipeline (per DECISIONS.md #2 - transcription accuracy and
timestamp accuracy are separate problems, and may use separate
components):
  1. An OpenAI transcription model (GPT Transcribe by default, or
     whisper-1/gpt-4o-transcribe via --model) converts the audio to plain
     text. This is the best-quality step but returns no reliable word
     timing for these newer models.
  2. WhisperX's forced-alignment stage (wav2vec2 CTC) aligns that text
     back onto the audio to recover timestamps. WhisperX's own
     transcription/ASR step is never used - only its alignment component.

For Chinese, the wav2vec2 alignment vocabulary is character-level, so
each entry in "words" below is one Hanzi/digit/punctuation mark, not a
linguistic word - chunker.py (Milestone 3) groups these into real words
via CKIP segmentation.

Output format:
    {"language": "zh", "text": "...", "words": [{"word","start","end"}]}

Setup: this file needs Python <=3.12 - torch/whisperx have no wheels for
Python 3.13, nor for any Python version on Intel macOS beyond torch
2.2.2. See requirements.txt for the full manual install steps.
"""
import argparse
import json
import subprocess
import sys
from pathlib import Path
from typing import Optional

import whisperx
from dotenv import load_dotenv
from openai import OpenAI

from glossary import apply_glossary, load_glossary

load_dotenv()

LANGUAGE = "zh"
TRANSCRIPTION_MODELS = ("gpt-transcribe", "gpt-4o-transcribe", "whisper-1")
DEFAULT_TRANSCRIPTION_MODEL = "gpt-transcribe"
ALIGN_DEVICE = "cpu"  # no CUDA/MPS available on this Mac

# WhisperX's own default zh alignment model - trained on Mainland-accented
# data. Override with --align_model if Taiwan-accented alignment quality
# looks off.
DEFAULT_ALIGN_MODEL = "jonatasgrosman/wav2vec2-large-xlsr-53-chinese-zh-cn"

TAIWAN_BIAS_PREAMBLE = (
    "以下是繁體中文（台灣用語）的逐字稿，請使用台灣慣用詞彙、用字與標點，"
    "不要使用簡體字或中國大陸用語。"
)

# TODO: paste your own glossary/proper-noun terms here (people, places,
# organizations, brand names) to bias transcription even before they're
# added to glossary.json, e.g.:
# MANUAL_PROMPT_TERMS = ["蔣萬安", "李四川", "都發局"]
MANUAL_PROMPT_TERMS: list[str] = []

# How many glossary terms may be injected into the transcription prompt.
#
# This is deliberately much smaller than the glossary itself. The glossary is
# now shared terms PLUS a logged-in user's personal terms (up to 100 of them —
# see MAX_ENTRIES_PER_USER in editor/app/api/glossary/route.ts), and
# transcription models have a small prompt budget and do not reliably retain a
# long prompt end-to-end. An unbounded term list can therefore push the
# TAIWAN_BIAS_PREAMBLE out of the model's effective window, which would silently
# break DECISIONS.md #1 (Taiwan usage, non-negotiable).
#
# Only the PROMPT is bounded. apply_glossary() still runs the full merged
# glossary over the transcript afterwards, so a term past this cap is still
# corrected — it just doesn't also get to bias the acoustic pass.
MAX_PROMPT_TERMS = 30


def build_initial_prompt(glossary: dict) -> str:
    """Traditional Chinese (Taiwan) bias instruction, plus known correct
    terms from glossary.json and MANUAL_PROMPT_TERMS above.

    The term list is capped at MAX_PROMPT_TERMS; the preamble is never
    truncated, since it carries DECISIONS.md #1."""
    # MANUAL_PROMPT_TERMS first: they're hand-picked specifically to bias
    # transcription, so they should never be the ones crowded out.
    manual = sorted(set(MANUAL_PROMPT_TERMS))
    from_glossary = sorted(set(glossary.values()) - set(manual))
    terms = (manual + from_glossary)[:MAX_PROMPT_TERMS]
    if not terms:
        return TAIWAN_BIAS_PREAMBLE
    return TAIWAN_BIAS_PREAMBLE + "常見詞彙：" + "、".join(terms)


def extract_audio(input_path: str, output_path: str) -> None:
    """Extract a small mono audio track with ffmpeg, so the file both
    fits under the transcription API's size limit and is a clean input
    for WhisperX's alignment stage."""
    subprocess.run(
        [
            "ffmpeg", "-y", "-i", input_path,
            "-vn", "-ac", "1", "-ar", "16000",
            "-acodec", "libmp3lame", "-b:a", "128k",
            output_path,
        ],
        check=True,
        capture_output=True,
    )


def get_duration_seconds(audio_path: str) -> float:
    result = subprocess.run(
        [
            "ffprobe", "-v", "error", "-show_entries", "format=duration",
            "-of", "default=noprint_wrappers=1:nokey=1", audio_path,
        ],
        check=True, capture_output=True, text=True,
    )
    return float(result.stdout.strip())


_align_model_cache: dict[Optional[str], tuple] = {}


def get_align_model(align_model_name: Optional[str]):
    """Load-and-cache the WhisperX alignment model, keyed by the override
    name so a long-lived process only pays the load cost once per model
    it's actually asked for."""
    if align_model_name not in _align_model_cache:
        _align_model_cache[align_model_name] = whisperx.load_align_model(
            language_code=LANGUAGE, device=ALIGN_DEVICE, model_name=align_model_name
        )
    return _align_model_cache[align_model_name]


def release_align_model() -> None:
    """Drop the cached WhisperX alignment model. The pipeline's align stage
    runs right before chunker.py loads its own (equally large) CKIP models
    - the two together were observed pushing the pipeline VM over its
    memory limit and getting OOM-killed mid-job. Caching the align model
    only pays off if something also frees it once the align stage is done,
    so service/jobs.py calls this before moving on to the chunk stage."""
    _align_model_cache.clear()


def transcribe_text(
    audio_path: str, model: str, initial_prompt: str, api_key: Optional[str] = None
) -> str:
    client = OpenAI(api_key=api_key)
    with open(audio_path, "rb") as f:
        response = client.audio.transcriptions.create(
            model=model,
            file=f,
            language=LANGUAGE,
            prompt=initial_prompt,
            response_format="json",
        )
    return response.text


def align_words(
    audio_path: str, text: str, duration: float, align_model_name: Optional[str]
) -> list[dict]:
    """Force-align `text` onto the audio via WhisperX's alignment stage
    only - its own ASR/transcription step is never invoked."""
    align_model, align_metadata = get_align_model(align_model_name)
    audio = whisperx.load_audio(audio_path)
    segments = [{"start": 0.0, "end": duration, "text": text}]
    result = whisperx.align(segments, align_model, align_metadata, audio, ALIGN_DEVICE)
    return [
        {"word": w["word"], "start": w["start"], "end": w["end"]}
        for w in result["word_segments"]
    ]


def transcribe_video(
    input_path: str,
    output_path: str = "transcript.json",
    model: str = DEFAULT_TRANSCRIPTION_MODEL,
    align_model_name: Optional[str] = None,
) -> dict:
    glossary = load_glossary()
    initial_prompt = build_initial_prompt(glossary)

    extracted_audio = str(Path(output_path).with_suffix("")) + "_audio.mp3"
    extract_audio(input_path, extracted_audio)
    duration = get_duration_seconds(extracted_audio)

    text = transcribe_text(extracted_audio, model, initial_prompt)
    words = align_words(extracted_audio, text, duration, align_model_name)

    transcript = {"language": LANGUAGE, "text": text, "words": words}
    transcript = apply_glossary(transcript, glossary)

    with open(output_path, "w", encoding="utf-8") as f:
        json.dump(transcript, f, ensure_ascii=False, indent=2)
        f.write("\n")

    Path(extracted_audio).unlink(missing_ok=True)

    print(f"Model: {model} (align: {align_model_name or DEFAULT_ALIGN_MODEL})")
    print(f"Words: {len(transcript['words'])}")
    print(f"Duration: {duration:.1f}s")
    print(f"Output: {output_path}")

    return transcript


def _cli():
    parser = argparse.ArgumentParser(
        description="Transcribe a video/audio file into a timestamped transcript JSON "
                     "(an OpenAI transcription model for text + WhisperX forced "
                     "alignment for timing)."
    )
    parser.add_argument("input", help="Path to the input video/audio file")
    parser.add_argument(
        "-o", "--output", default="transcript.json", help="Output transcript JSON path"
    )
    parser.add_argument(
        "--model", default=DEFAULT_TRANSCRIPTION_MODEL, choices=TRANSCRIPTION_MODELS,
        help="Transcription model for the text step, for side-by-side comparison "
             "(default: %(default)s). The WhisperX alignment stage is unaffected by "
             "this choice.",
    )
    parser.add_argument(
        "--align_model", default=None,
        help=f"WhisperX alignment model override (default: {DEFAULT_ALIGN_MODEL}, "
             "which is trained on Mainland-accented data - swap this if "
             "Taiwan-accented alignment quality looks off).",
    )
    args = parser.parse_args()

    if not Path(args.input).exists():
        print(f"File not found: {args.input}", file=sys.stderr)
        sys.exit(1)

    transcribe_video(args.input, args.output, model=args.model, align_model_name=args.align_model)


if __name__ == "__main__":
    _cli()
