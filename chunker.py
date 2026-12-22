"""Milestone 3: turn a word-level timestamped transcript JSON (from
transcribe.py) into suggested caption elements.

Pipeline:
  1. CKIP Transformers segments the transcript's character sequence into
     words/phrases and tags each with a part of speech (Academia Sinica's
     Traditional Chinese models), and each segment is mapped back to a
     timestamp range using the original per-character/word timing data.
  2. Punctuation is dropped, since captions read better without it - but
     first its timing is folded into the preceding word and the clause
     boundary it marked is recorded, because both are wanted in step 3.
     Pass keep_punctuation=True to leave the marks in.
  3. Line breaks are chosen for the whole transcript at once, by lowest
     total cost: how far each line falls short of max_chars_per_line, plus
     what the break costs grammatically (breaking between an adverb and its
     verb, or after 的, reads badly), minus a bonus where the speaker paused
     or a clause ended. Filling each line greedily instead is what strands
     words like 無法 | 解決 on separate lines, so it is only available as
     break_strategy="char_count" for comparison. A segment is never split.
  4. Lines are packed into elements, up to lines_per_element lines each.

Output: a list of elements, each {"lines": [str, ...], "start": float,
"end": float}.

Setup: needs the same Python <=3.12 environment as transcribe.py (torch
has no wheels for Python 3.13 / Intel macOS beyond 2.2.2). First run
downloads the CKIP bert-base word-segmentation model (~400MB) from
Hugging Face to ~/.cache/huggingface/hub.
"""
import argparse
import json
import sys
from pathlib import Path
from typing import Optional

from ckip_transformers.nlp import CkipPosTagger, CkipWordSegmenter

DEFAULT_MAX_CHARS_PER_LINE = 6
DEFAULT_LINES_PER_ELEMENT = 2
BREAK_STRATEGIES = ("phrase_and_timing", "char_count")
DEFAULT_BREAK_STRATEGY = "phrase_and_timing"

# A segment's trailing character is treated as holding a pause when its
# duration is this many times the surrounding average.
_PAUSE_RATIO = 1.5

# How much a line being short of the limit costs, per character squared.
# Kept at 1 so the grammar penalties below are denominated in "characters
# of slack I would give up to avoid this break".
_LENGTH_WEIGHT = 1.0
# A line this short is an orphan and looks wrong on screen regardless.
_ORPHAN_PENALTY = 6.0
# Breaking where the speaker actually paused is worth some slack.
_PAUSE_BONUS = 3.0
# Breaking where a sentence or clause ended is worth a lot more. The bonus
# for a full stop deliberately outweighs every penalty in _break_cost: if
# the sentence ended there, that is the right place to break even when the
# last word is 的.
_SENTENCE_BONUS = 16.0
_CLAUSE_BONUS = 7.0

_SENTENCE_MARKS = "。！？!?…"

# Cost of breaking a line between two segments, by their part of speech.
# CKIP uses the Academia Sinica tagset: DE is 的/之/得/地, D is an adverb,
# V* verbs, N* nouns, P a preposition/coverb, Neu a number, Nf a measure
# word, T a sentence-final particle, SHI 是, Caa a conjunction.
_VERB = ("VA", "VB", "VC", "VD", "VE", "VF", "VG", "VH", "VI", "VJ", "VK", "VL")


def _break_cost(left_pos: str, right_pos: str) -> float:
    """How bad it is to end a line after `left_pos` and start the next with
    `right_pos`. These encode the splits that read worst in a caption:
    tearing a word away from the particle or head it governs."""
    if left_pos == "DE":
        return 12.0  # a line must never end on 的
    if left_pos == "Neu" and right_pos == "Nf":
        return 12.0  # never split a number from its measure word
    if left_pos == "D" and right_pos.startswith("V"):
        return 8.0  # 無法 | 解決 - adverb torn from its verb
    if left_pos == "SHI":
        return 8.0
    if right_pos == "T":
        return 8.0  # sentence-final particle stranded on the next line
    if left_pos == "P":
        return 5.0  # 被/把 belongs with the verb it marks
    if left_pos == "Caa" or right_pos == "Caa":
        return 4.0
    if left_pos == "D" and right_pos == "D":
        return 3.0
    if right_pos == "DE":
        return 2.0  # 的問題 starting a line is acceptable, not ideal
    return 0.0


_ws_driver: Optional[CkipWordSegmenter] = None
_pos_driver: Optional[CkipPosTagger] = None


def _get_ws_driver() -> CkipWordSegmenter:
    global _ws_driver
    if _ws_driver is None:
        _ws_driver = CkipWordSegmenter(model="bert-base", device=-1)
    return _ws_driver


def _get_pos_driver() -> CkipPosTagger:
    global _pos_driver
    if _pos_driver is None:
        _pos_driver = CkipPosTagger(model="bert-base", device=-1)
    return _pos_driver


def release_drivers() -> None:
    """Drop the cached CKIP word-segmentation/POS-tagging models, mirroring
    transcribe.py's release_align_model(). A long-running caller
    should call this after the chunk stage so these models and the next job's WhisperX align model
    are never resident together - see release_align_model()'s docstring."""
    global _ws_driver, _pos_driver
    _ws_driver = None
    _pos_driver = None


def segment_words(transcript: dict) -> list[dict]:
    """Run CKIP word segmentation over the transcript's word/character
    sequence and map each resulting segment back to a timestamp range.

    Returns a list of {"text", "start", "end"} dicts.
    """
    words = transcript.get("words", [])
    chars = []  # (char, start, end) for every character across all entries
    for entry in words:
        for ch in entry.get("word", ""):
            chars.append((ch, entry["start"], entry["end"]))
    joined = "".join(c[0] for c in chars)

    if not joined:
        return []

    ws_driver = _get_ws_driver()
    [ckip_segments] = ws_driver([joined])

    reconstructed = "".join(ckip_segments)
    if reconstructed != joined:
        raise ValueError(
            "CKIP segmentation did not reconstruct the original text "
            f"exactly (got {len(reconstructed)} chars, expected {len(joined)}); "
            "cannot reliably map segments back to timestamps."
        )

    # Tagging runs on the segmented words, and needs the punctuation still
    # in place to read the sentence structure correctly - which is why
    # punctuation is dropped afterwards rather than before.
    [ckip_pos] = _get_pos_driver()([ckip_segments], use_delim=False)

    segments = []
    cursor = 0
    for seg_text, seg_pos in zip(ckip_segments, ckip_pos):
        n = len(seg_text)
        seg_chars = chars[cursor:cursor + n]
        segments.append({
            "text": seg_text,
            "pos": seg_pos,
            "start": seg_chars[0][1],
            "end": seg_chars[-1][2],
            # Per-character timing, carried through to the output so the
            # Milestone 4 editor can look up the existing timestamp at any
            # split point instead of recomputing one (DECISIONS.md #3).
            "chars": [{"t": c, "s": s, "e": e} for c, s, e in seg_chars],
            # Duration of just the segment's last character. WhisperX's
            # forced alignment leaves no idle time between characters (each
            # character's start equals the previous one's end), so a pause
            # shows up as CTC alignment absorbing the silence into the
            # trailing character's own span, not as a gap between segments.
            "_trailing_duration": seg_chars[-1][2] - seg_chars[-1][1],
        })
        cursor += n

    return segments


def is_punctuation(segment: dict) -> bool:
    """CKIP tags every punctuation mark with a *CATEGORY part of speech,
    which is more reliable than keeping our own list of marks."""
    return segment.get("pos", "").endswith("CATEGORY")


def strip_punctuation(segments: list[dict]) -> list[dict]:
    """Drop punctuation from the captions, handing its time span to the
    word before it.

    Captions read better without punctuation, but the marks are not dead
    weight: they carry two signals worth keeping.

    The first is timing - a pause in speech is absorbed by whatever token
    covers it, very often the comma or full stop - so the previous word is
    extended to cover the removed span, keeping the timeline continuous and
    the pause detectable.

    The second is structure. A mark is the clearest evidence of where a
    clause ended, and that is exactly where a caption wants to break, so the
    word before it is flagged instead of simply losing the information.
    """
    kept: list[dict] = []
    for segment in segments:
        if not is_punctuation(segment):
            kept.append(dict(segment))
            continue
        if not kept:
            continue  # leading punctuation has nothing to attach to
        previous = kept[-1]
        previous["end"] = segment["end"]
        previous["chars"] = list(previous["chars"])
        last_char = dict(previous["chars"][-1])
        last_char["e"] = segment["end"]
        previous["chars"][-1] = last_char
        previous["_trailing_duration"] = last_char["e"] - last_char["s"]
        strong = any(c in _SENTENCE_MARKS for c in segment["text"])
        if strong or not previous.get("_boundary"):
            previous["_boundary"] = "sentence" if strong else "clause"
    return kept


def _pause_flags(segments: list[dict]) -> list[bool]:
    """Which segments end on a noticeable pause, judged against the local
    average rather than a fixed threshold so it adapts to speaking rate."""
    durations = [s["_trailing_duration"] for s in segments]
    if not durations:
        return []
    average = sum(durations) / len(durations)
    return [d >= _PAUSE_RATIO * average for d in durations]


def _pack_lines_greedy(segments: list[dict], max_chars_per_line: int) -> list[list[dict]]:
    """Fill each line to the limit. Kept as break_strategy="char_count" so
    the grammar-aware result can be compared against a plain one."""
    lines: list[list[dict]] = []
    current: list[dict] = []
    current_len = 0
    for seg in segments:
        seg_len = len(seg["text"])
        if current and current_len + seg_len > max_chars_per_line:
            lines.append(current)
            current = []
            current_len = 0
        current.append(seg)
        current_len += seg_len
    if current:
        lines.append(current)
    return lines


def _pack_lines_balanced(segments: list[dict], max_chars_per_line: int) -> list[list[dict]]:
    """Choose all the line breaks at once, by lowest total cost.

    Filling each line greedily is what produces the bad splits: it takes
    whatever fits and leaves the rest stranded, so an adverb ends up parted
    from its verb just because the limit fell between them. Scoring whole
    layouts instead lets the breaker give up a couple of characters of slack
    to break where the sentence actually joins.

    The cost of a layout is, for each line, how far short of the limit it
    falls, plus a penalty for the grammatical seam it breaks on (see
    _break_cost) and a discount when the speaker paused there.
    """
    n = len(segments)
    if n == 0:
        return []

    lengths = [len(s["text"]) for s in segments]
    pauses = _pause_flags(segments)

    # best[i] = cost of laying out segments[i:]; choice[i] = where to break.
    # The base case is the empty tail at n, not the start.
    best = [float("inf")] * n + [0.0]
    choice = [n] * (n + 1)

    for i in range(n - 1, -1, -1):
        line_len = 0
        for j in range(i, n):
            line_len += lengths[j]
            # A single segment longer than the limit still has to go
            # somewhere - never split a word - so only stop extending once
            # the line holds more than one segment.
            if line_len > max_chars_per_line and j > i:
                break

            slack = max_chars_per_line - line_len
            cost = _LENGTH_WEIGHT * slack * slack
            if line_len <= 1 and n > 1:
                cost += _ORPHAN_PENALTY

            if j + 1 < n:
                cost += _break_cost(segments[j].get("pos", ""), segments[j + 1].get("pos", ""))
                if pauses[j]:
                    cost -= _PAUSE_BONUS
                boundary = segments[j].get("_boundary")
                if boundary == "sentence":
                    cost -= _SENTENCE_BONUS
                elif boundary == "clause":
                    cost -= _CLAUSE_BONUS
            else:
                # The last line is allowed to be short without penalty.
                cost = 0.0 if line_len <= max_chars_per_line else cost

            total = cost + best[j + 1]
            if total < best[i]:
                best[i] = total
                choice[i] = j + 1

    lines: list[list[dict]] = []
    i = 0
    while i < n:
        j = choice[i]
        lines.append(segments[i:j])
        i = j
    return lines


def pack_lines(
    segments: list[dict],
    max_chars_per_line: int = DEFAULT_MAX_CHARS_PER_LINE,
    break_strategy: str = DEFAULT_BREAK_STRATEGY,
) -> list[list[dict]]:
    """Pack segments into lines, never splitting a segment across lines."""
    if break_strategy not in BREAK_STRATEGIES:
        raise ValueError(f"Unknown break_strategy: {break_strategy!r}")
    if break_strategy == "char_count":
        return _pack_lines_greedy(segments, max_chars_per_line)
    return _pack_lines_balanced(segments, max_chars_per_line)


def pack_elements(
    lines: list[list[dict]], lines_per_element: int = DEFAULT_LINES_PER_ELEMENT
) -> list[dict]:
    """Group up to `lines_per_element` lines per caption element.

    "line_chars" runs parallel to "lines" and carries each line's original
    per-character timestamps, so downstream editing can split/merge by
    looking timing up rather than re-deriving it.
    """
    elements = []
    for i in range(0, len(lines), lines_per_element):
        group = lines[i:i + lines_per_element]
        elements.append({
            "lines": ["".join(seg["text"] for seg in line) for line in group],
            "line_chars": [
                [c for seg in line for c in seg["chars"]] for line in group
            ],
            "start": group[0][0]["start"],
            "end": group[-1][-1]["end"],
        })
    return elements


def chunk_transcript(
    transcript: dict,
    max_chars_per_line: int = DEFAULT_MAX_CHARS_PER_LINE,
    lines_per_element: int = DEFAULT_LINES_PER_ELEMENT,
    break_strategy: str = DEFAULT_BREAK_STRATEGY,
    keep_punctuation: bool = False,
) -> list[dict]:
    segments = segment_words(transcript)
    if not keep_punctuation:
        segments = strip_punctuation(segments)
    lines = pack_lines(segments, max_chars_per_line, break_strategy)
    return pack_elements(lines, lines_per_element)


def _cli():
    parser = argparse.ArgumentParser(
        description="Chunk a transcript JSON into suggested caption elements."
    )
    parser.add_argument("transcript", help="Path to the input transcript JSON")
    parser.add_argument(
        "-o", "--output", default="elements.json", help="Output elements JSON path"
    )
    parser.add_argument(
        "--max-chars-per-line", type=int, default=DEFAULT_MAX_CHARS_PER_LINE
    )
    parser.add_argument(
        "--lines-per-element", type=int, default=DEFAULT_LINES_PER_ELEMENT
    )
    parser.add_argument(
        "--break-strategy", choices=BREAK_STRATEGIES, default=DEFAULT_BREAK_STRATEGY
    )
    parser.add_argument(
        "--keep-punctuation", action="store_true",
        help="Keep punctuation in the captions (dropped by default).",
    )
    args = parser.parse_args()

    if not Path(args.transcript).exists():
        print(f"File not found: {args.transcript}", file=sys.stderr)
        sys.exit(1)

    with open(args.transcript, encoding="utf-8") as f:
        transcript = json.load(f)

    elements = chunk_transcript(
        transcript,
        max_chars_per_line=args.max_chars_per_line,
        lines_per_element=args.lines_per_element,
        break_strategy=args.break_strategy,
        keep_punctuation=args.keep_punctuation,
    )

    with open(args.output, "w", encoding="utf-8") as f:
        json.dump(elements, f, ensure_ascii=False, indent=2)
        f.write("\n")

    print(f"Elements: {len(elements)}")
    print(f"Output: {args.output}")


if __name__ == "__main__":
    _cli()
