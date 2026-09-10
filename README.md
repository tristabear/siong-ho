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

Milestones 1-4 implemented and tested end to end on a real video.

## Pipeline

```
video ──► transcribe.py ──► transcript.json ──► chunker.py ──► elements.json ──► editor/ ──► .srt
```

The editor can drive that whole chain for you: drop a video on its landing
page and it runs the pipeline server-side, shows each stage as it goes, and
opens the result in the editor. `pipeline.py` is the orchestrator — it adds
no logic of its own, just calls the same functions in order and prints one
JSON progress record per stage.

You can still run each step by hand:

| Stage | Command | Output |
| --- | --- | --- |
| 1/2. Transcribe + align | `python transcribe.py <video>` | `transcript.json` — text plus per-character timestamps |
| 3. Chunk into captions | `python chunker.py transcript.json` | `elements.json` — suggested lines/elements, each carrying its characters' timing |
| | `--keep-punctuation` | leaves punctuation in; by default it is dropped |
| 4. Edit and export | `cd editor && npm run dev` | a standard `.srt` |
| all of the above | `python pipeline.py <video> --out elements.json` | `elements.json`, with progress on stdout |

`glossary.py` holds correction pairs (`python glossary.py add "wrong" "right"`).
They bias the transcription prompt and are applied as a find-replace pass
before a transcript is considered final.

## Setup

**Python side** — requires Python <= 3.12; see the notes at the top of
[requirements.txt](requirements.txt) for why, and for the Intel-Mac
specifics.

```bash
python3.11 -m venv venv && source venv/bin/activate
pip install -r requirements.txt
```

First run downloads the alignment model (~1.2GB) and the CKIP segmentation
and part-of-speech models (~400MB each) into `~/.cache/huggingface/hub`.

Run the Python test suite with:

```bash
pip install -r requirements-dev.txt && python -m pytest
```

**Editor** — no build tooling beyond Node:

```bash
cd editor
npm install
npm run dev     # then open the printed Network URL on your phone
npm test        # timing-preservation tests
```

The interface is in Traditional Chinese and set in jf open 粉圓
(`editor/app/fonts/`), converted to woff2 (4.9MB → 2.2MB) so it is not a
painful download on a phone.

The editor talks to the pipeline over HTTP (see Deployment below) rather
than running it as a local subprocess. To develop against a local pipeline
instead of the hosted Fly.io one, run the service alongside the editor:

```bash
source venv/bin/activate
export PIPELINE_SHARED_SECRET=dev-secret   # any string; the service rejects requests without one
uvicorn service.main:app --reload --port 8080   # from the repo root
```

Then in `editor/.env.local`, set `PIPELINE_SERVICE_URL=http://localhost:8080`
and `PIPELINE_SHARED_SECRET=dev-secret` to match.

To reach the app from a phone, its LAN address must be listed in
`allowedDevOrigins` in [editor/next.config.ts](editor/next.config.ts) —
otherwise Next blocks the dev resources and the page loads unstyled. Update
it if your machine's address changes.

## Deployment

The editor (Next.js) and the pipeline (audio extraction, transcription,
alignment, chunking) deploy separately:

- **Pipeline service** — deploys to Fly.io from the Dockerfile at the
  repo root. See `fly.toml`. Requires `PIPELINE_SHARED_SECRET` set via
  `fly secrets set`.
- **Editor** — deploys to Vercel from `editor/`. Requires these env vars
  in the Vercel project settings:
  - `NEXT_PUBLIC_SUPABASE_URL`, `NEXT_PUBLIC_SUPABASE_ANON_KEY` — from
    the Supabase project's Settings → API.
  - `PIPELINE_SERVICE_URL` — the Fly.io app's URL (e.g.
    `https://caption-tool-pipeline.fly.dev`).
  - `PIPELINE_SHARED_SECRET` — must match what was set on the Fly.io
    side.
  - `UPSTASH_REDIS_REST_URL`, `UPSTASH_REDIS_REST_TOKEN` — from an
    Upstash Redis database (free tier), for IP-based rate limiting on
    pipeline uploads. Without these, rate limiting silently no-ops —
    fine for local dev, not for production.

Add the production URL's `/auth/callback` to Supabase's allowed redirect
URLs before the first production login.

## How captions are broken up

Line breaks are chosen for the whole transcript at once, by lowest total
cost, rather than by filling each line to the limit. Greedy filling is what
produces breaks like `無法 | 解決` — it takes whatever fits and strands the
rest. Scoring whole layouts lets the breaker give up a couple of characters
of slack to break where the sentence actually joins.

The cost of a break combines:

- **Grammar**, from CKIP's part-of-speech tags: ending a line on 的, splitting
  an adverb from its verb, or a number from its measure word all cost a lot.
- **Length**, how far each line falls short of the limit.
- **Pauses and clause ends**, which earn a discount — a full stop's bonus
  deliberately outweighs every penalty, because if the sentence ended there,
  that is the right place to break.

Punctuation is dropped from the captions, but only after its timing has been
folded into the preceding word and the clause boundary it marked has been
recorded — both are wanted for the scoring above. `--keep-punctuation` keeps
the marks; `--break-strategy char_count` restores the old greedy filling for
comparison.

The result is a starting suggestion. The editor is where you adjust it.

## How the editor protects timing

DECISIONS.md #3 says timestamps are source data. In the editor every
character is a token carrying the timestamp alignment gave it:

- **Splitting and merging** only regroup existing tokens, so a new caption
  starts at the timestamp its first character already had.
- **Typing** re-tokenizes the line by longest-common-subsequence, so every
  character the edit did not touch keeps its exact original timestamp.
  Characters you type have no source timing and are marked as such rather
  than being given an invented one.
- **A caption with no timed characters left** is labelled 推估 in the
  UI and only borrows a span from its neighbours at export time.

Characters you type carry a wavy underline in the editor, so it is always
visible which parts of a caption are no longer backed by the audio.
Replacing three characters with seven is fine: the caption keeps the span of
whatever original characters remain around them, and only turns 推估 once
none are left.

While a run's audio is still on the server, each caption has a play button
that plays just its own span - usually quicker than reading a timecode. The
audio is discarded when you start another video, so a restored session shows
the timecode instead.

Editing itself happens entirely in the browser, and work in progress is kept
in `localStorage` so a phone refresh does not lose edits.

### Where your video and key go

Uploading a **video** sends it, via the Next.js editor, to the pipeline
service — a self-hosted instance on Fly.io, operated by whoever runs this
app, not a third party. It's saved to a temp directory there and processed
in full: audio extraction, alignment, glossary, and chunking all run on
that service. Its temp directory (including the uploaded video) is deleted
as soon as the job finishes or is cancelled — see DECISIONS.md #8.

The extracted audio is separately sent to **OpenAI** for transcription
using **your own OpenAI API key** (BYOK — see DECISIONS.md #8), which is
what `transcribe.py` has always done. Your key is stored only in browser
`localStorage` and sent per-request in a header; it is never written to
any database.

A job's state lives on the pipeline service, not in the Next.js dev
server, so restarting `npm run dev` no longer loses an in-flight job. If
the pipeline service itself is unreachable, the editor reports that
rather than hanging. Job data (video, transcript, audio) is never written
to a database — only saved projects and the glossary are, per
DECISIONS.md #7.

### Word-level timing

The SRT is written as UTF-8 **with a byte-order mark**, LF line endings and
a single trailing newline. The BOM is there because subtitle tools that do
not assume UTF-8 will otherwise guess an encoding, and a wrong guess on
Chinese text (Big5, GBK) means mojibake or a refused import.

The SRT export is the deliverable (DECISIONS.md #4). There is also a
**Word timings** export, a JSON sidecar with per-character timing, because
standard SRT has no way to carry sub-cue timing.
