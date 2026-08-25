"""Run the whole caption pipeline for one video, reporting progress.

This is an orchestrator, not new pipeline logic: it calls the same
functions transcribe.py, glossary.py and chunker.py already expose, in the
order the milestones define -

    audio extraction -> transcription -> forced alignment
        -> glossary corrections -> caption chunking

The only thing it adds is progress reporting. Each stage prints one JSON
object to stdout as it begins, so a caller can show which step is running
during a job that takes minutes. Everything the underlying libraries write
(model download bars, warnings) goes to stderr and is left alone, so stdout
stays a clean stream of progress records.

Usage:
    python pipeline.py <video> --out elements.json
"""
import argparse
import json
import subprocess
import sys
import traceback
from pathlib import Path

from chunker import (
    DEFAULT_BREAK_STRATEGY,
    DEFAULT_LINES_PER_ELEMENT,
    DEFAULT_MAX_CHARS_PER_LINE,
    chunk_transcript,
)
from glossary import apply_glossary, load_glossary
from transcribe import (
    DEFAULT_TRANSCRIPTION_MODEL,
    LANGUAGE,
    TRANSCRIPTION_MODELS,
    align_words,
    build_initial_prompt,
    extract_audio,
    get_duration_seconds,
    transcribe_text,
)


def emit(stage: str, message: str, **extra) -> None:
    """One progress record per line, flushed so the caller sees it live."""
    print(json.dumps({"stage": stage, "message": message, **extra}), flush=True)


def run(args) -> int:
    audio_path = str(Path(args.out).with_suffix("")) + "_audio.mp3"

    try:
        glossary = load_glossary()

        emit("audio", "Extracting audio")
        try:
            extract_audio(args.video, audio_path)
            duration = get_duration_seconds(audio_path)
        except subprocess.CalledProcessError as exc:
            # extract_audio captures ffmpeg's output, so the raw reason is
            # only on the exception. Put it on stderr for the detail pane
            # and replace the command dump with something readable.
            detail = exc.stderr
            if isinstance(detail, bytes):
                detail = detail.decode("utf-8", "replace")
            if detail:
                print(detail, file=sys.stderr)
            raise RuntimeError(
                "Could not read that file as audio or video. "
                "Check that it is a media file ffmpeg understands."
            ) from exc

        emit("transcribe", "Transcribing speech", duration=duration, model=args.model)
        text = transcribe_text(audio_path, args.model, build_initial_prompt(glossary))

        emit("align", "Aligning word timestamps", characters=len(text))
        words = align_words(audio_path, text, duration, args.align_model)

        emit("glossary", "Applying glossary corrections", words=len(words))
        transcript = {"language": LANGUAGE, "text": text, "words": words}
        transcript = apply_glossary(transcript, glossary)

        if args.transcript_out:
            with open(args.transcript_out, "w", encoding="utf-8") as f:
                json.dump(transcript, f, ensure_ascii=False, indent=2)
                f.write("\n")

        emit("chunk", "Grouping into captions")
        elements = chunk_transcript(
            transcript,
            max_chars_per_line=args.max_chars_per_line,
            lines_per_element=args.lines_per_element,
            break_strategy=args.break_strategy,
        )

        with open(args.out, "w", encoding="utf-8") as f:
            json.dump(elements, f, ensure_ascii=False, indent=2)
            f.write("\n")

        emit(
            "done",
            "Finished",
            elements=len(elements),
            words=len(transcript["words"]),
            duration=duration,
            # The editor plays this back while you check the captions, so
            # it outlives the run. The caller owns deleting it.
            audio=audio_path if args.keep_audio else None,
        )
        return 0

    except Exception as exc:  # surfaced to the caller as a progress record
        emit("error", str(exc) or exc.__class__.__name__, type=exc.__class__.__name__)
        traceback.print_exc(file=sys.stderr)
        return 1

    finally:
        if not args.keep_audio:
            Path(audio_path).unlink(missing_ok=True)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("video", help="Path to the input video/audio file")
    parser.add_argument("--out", required=True, help="Where to write the elements JSON")
    parser.add_argument("--transcript-out", default=None, help="Optionally keep the transcript JSON")
    parser.add_argument("--model", default=DEFAULT_TRANSCRIPTION_MODEL, choices=TRANSCRIPTION_MODELS)
    parser.add_argument("--align-model", default=None)
    parser.add_argument("--max-chars-per-line", type=int, default=DEFAULT_MAX_CHARS_PER_LINE)
    parser.add_argument("--lines-per-element", type=int, default=DEFAULT_LINES_PER_ELEMENT)
    parser.add_argument("--break-strategy", default=DEFAULT_BREAK_STRATEGY)
    parser.add_argument(
        "--keep-audio", action="store_true",
        help="Keep the extracted audio next to the output so it can be played back.",
    )
    args = parser.parse_args()

    if not Path(args.video).exists():
        emit("error", f"File not found: {args.video}", type="FileNotFoundError")
        sys.exit(1)

    sys.exit(run(args))


if __name__ == "__main__":
    main()
