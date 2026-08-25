"""Glossary of known correction pairs (wrong_term -> right_term), applied
as a find-replace pass over transcript JSON before it's considered final.
"""
import json
import sys
from pathlib import Path

GLOSSARY_PATH = Path(__file__).parent / "glossary.json"


def load_glossary(path: Path = GLOSSARY_PATH) -> dict:
    path = Path(path)
    if not path.exists():
        return {}
    with path.open("r", encoding="utf-8") as f:
        return json.load(f)


def save_glossary(glossary: dict, path: Path = GLOSSARY_PATH) -> None:
    path = Path(path)
    with path.open("w", encoding="utf-8") as f:
        json.dump(glossary, f, ensure_ascii=False, indent=2, sort_keys=True)
        f.write("\n")


def add_term(wrong: str, right: str, path: Path = GLOSSARY_PATH) -> dict:
    glossary = load_glossary(path)
    glossary[wrong] = right
    save_glossary(glossary, path)
    return glossary


def apply_glossary(transcript: dict, glossary: dict | None = None) -> dict:
    """Find-replace pass over a transcript JSON (Milestone 1/2 format:
    {"language": ..., "text": ..., "words": [{"word", "start", "end"}, ...]}).

    For Chinese, WhisperX's forced alignment produces one "word" entry per
    character (its wav2vec2 vocabulary is character-level), so a glossary
    term like "督發局" -> "都發局" never matches if we search whole "word"
    entries individually. Instead this searches the *concatenated*
    character sequence and splices corrections back onto the underlying
    per-character timestamps:
      - same-length corrections (the common case for homophone fixes)
        keep each character's original timestamp;
      - length-changing corrections collapse the matched span into a
        single entry spanning its original start/end, since there is no
        real audio alignment for characters that were added or removed.
    Timestamps are never recomputed beyond this splicing, per the
    "timestamp data is source data" rule in DECISIONS.md.
    """
    if glossary is None:
        glossary = load_glossary()
    if not glossary:
        return transcript

    corrected = dict(transcript)

    if "text" in corrected:
        text = corrected["text"]
        for wrong, right in glossary.items():
            text = text.replace(wrong, right)
        corrected["text"] = text

    if "words" in corrected:
        corrected["words"] = _apply_glossary_to_words(corrected["words"], glossary)

    return corrected


def _apply_glossary_to_words(words: list, glossary: dict) -> list:
    if not words or not glossary:
        return words

    chars = []  # (char, start, end) for every character across all entries
    for entry in words:
        for ch in entry.get("word", ""):
            chars.append((ch, entry["start"], entry["end"]))
    joined = "".join(c[0] for c in chars)

    terms_longest_first = sorted(glossary.items(), key=lambda kv: -len(kv[0]))
    spans = []  # (start_idx, end_idx_exclusive, right_term)
    i = 0
    while i < len(joined):
        for wrong, right in terms_longest_first:
            if wrong and joined.startswith(wrong, i):
                spans.append((i, i + len(wrong), right))
                i += len(wrong)
                break
        else:
            i += 1

    if not spans:
        return words

    new_words = []
    cursor = 0
    for start, end, right in spans:
        for idx in range(cursor, start):
            ch, cstart, cend = chars[idx]
            new_words.append({"word": ch, "start": cstart, "end": cend})
        if end - start == len(right):
            for offset, ch in enumerate(right):
                _, cstart, cend = chars[start + offset]
                new_words.append({"word": ch, "start": cstart, "end": cend})
        else:
            new_words.append(
                {"word": right, "start": chars[start][1], "end": chars[end - 1][2]}
            )
        cursor = end
    for idx in range(cursor, len(chars)):
        ch, cstart, cend = chars[idx]
        new_words.append({"word": ch, "start": cstart, "end": cend})

    return new_words


def _cli(argv):
    if len(argv) == 4 and argv[1] == "add":
        wrong, right = argv[2], argv[3]
        add_term(wrong, right)
        print(f"Added glossary term: {wrong!r} -> {right!r}")
    else:
        print('Usage: python glossary.py add "wrong" "right"')
        sys.exit(1)


if __name__ == "__main__":
    _cli(sys.argv)
