# caption-tool

## Project Goal

A local tool for turning a video file into a clean, standard SRT caption
file, with a human editing step in between.

The workflow:

1. **Upload a video file.**
2. **Transcribe** it into Traditional Chinese (Taiwan usage), producing a
   transcript with **word-level timestamps**.
3. **Auto-recommend word changes** (e.g. wrong characters, punctuation,
   phrasing) for the user to accept or reject.
4. **Edit the transcript** via a phone-usable text editor, with **zero
   timing drift** — editing text must never silently shift or recompute
   the underlying timestamps.
5. **Export a clean, standard SRT file** that can be imported into any
   compatible video editing or captioning application (e.g. VLLO) for
   final styling and rendering.

This project is only responsible for getting from "raw video" to
"accurate, well-timed SRT file." Anything after that (styling, animation,
rendering) is out of scope — see [DECISIONS.md](DECISIONS.md) for the
non-negotiable architectural principles behind this scope.

## Status

Early setup. No milestones implemented yet.
