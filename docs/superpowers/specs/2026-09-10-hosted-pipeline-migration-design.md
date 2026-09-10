# Hosted Pipeline Migration — Design

## Context

`caption-tool` currently only works when run on the same machine as its
Next.js dev server: `editor/lib/server/jobs.ts` spawns a local Python
subprocess (`pipeline.py`) that requires a local Python 3.11 venv with
torch, WhisperX, and `ckip-transformers` installed, plus `ffmpeg` on PATH.
That's fine for one developer on one laptop, but it's the direct blocker
to packaging this tool for other people to use — nobody else has that
environment, and it can't be deployed to a normal host (e.g. Vercel)
as-is.

Supabase auth/persistence (decision #7) and the OpenAI BYOK key UI
(decision #8) are already built (`AuthPanel.tsx`, `ApiKeyGate.tsx`,
`api/projects/*`). This spec covers the remaining piece: getting the
transcription pipeline itself off the local machine.

## Decision this revises

[DECISIONS.md](../../../DECISIONS.md) #8 currently says "Replicate is used
for WhisperX alignment." During design, we found the Replicate model that
fit this use case (`cureau/force-align-wordstamps`) is built on
stable-ts/faster-whisper, not WhisperX's wav2vec2 CTC forced-alignment —
a different, coarser alignment mechanism with no documented Chinese
support and no way to select an alignment checkpoint. That's a poor fit
for a pipeline that specifically needs character-level Chinese alignment
and the ability to swap in a better Taiwan-accented model later.

**Revised:** WhisperX alignment moves to a self-hosted always-on service
(see below) instead of Replicate. This gives full control over the
alignment checkpoint and avoids depending on a third-party model with an
unverified fit. `DECISIONS.md` #8 should be updated once this ships to
read "self-hosted" rather than "Replicate" for the alignment half; the
BYOK-for-OpenAI half of #8 is unchanged.

## Out of scope

`glossary.py` still reads a local `glossary.json`, never wired to the
`glossary_entries` Supabase table from decision #7 — today it's a no-op
tied to no particular user. This migration carries that step forward
unchanged (still applies the same static local list). Wiring glossary to
per-user Supabase data is a separate, smaller follow-up.

## Architecture

Two services, unchanged deployment split for everything else:

- **Next.js editor (Vercel)** — auth, project persistence, upload
  receiving, and now a thin proxy to the pipeline service. No pipeline
  logic lives here.
- **Pipeline service (Fly.io, always-on)** — a FastAPI wrapper around the
  existing `pipeline.py` stages (audio extraction, OpenAI transcription,
  WhisperX alignment, glossary, CKIP chunking), running as one long-lived
  process instead of a per-request CLI invocation.

This mirrors today's pipeline almost exactly — the only conceptual shift
is "spawned locally" becomes "reached over HTTP," which is why Section
1's earlier idea of a Supabase-backed job table was dropped: an always-on
Fly.io process doesn't have the statelessness problem a serverless
function would, so it can hold job state in memory exactly like
`jobs.ts` does today.

## API contract (Fly.io pipeline service)

- `POST /jobs` — starts a job. Body: video bytes (streamed) + query params
  (`maxCharsPerLine`, `linesPerElement`) + headers (`x-openai-key`,
  shared-secret auth header). Returns `{jobId, stage}` immediately;
  processing continues as a background task in-process.
- `GET /jobs/{id}` — same `Job` shape `jobs.ts` already returns today
  (`stage`, `message`, `meta`, `elements` once done, `error`/`detail` on
  failure).
- `GET /jobs/{id}/audio` — audio playback, same as today's
  `api/pipeline/[jobId]/audio` route.
- `DELETE /jobs/{id}` — cancel, same semantics as today's `cancelJob`.

`editor/app/api/pipeline/*` routes change from "write to temp file, spawn
Python" to "stream the request through to the Fly.io service, proxy the
response" — no change to the frontend (`UploadPanel.tsx`, the polling
logic in `page.tsx`) since the shape is identical.

The Fly box stays Supabase-agnostic and holds no state between jobs; only
Next.js talks to Supabase.

## Model loading & sizing

Today's CLI reloads the WhisperX align model and CKIP models on every
invocation — fine for a one-shot process, wasteful for a long-lived
server. The FastAPI service loads both once at startup and keeps them
resident in memory for the life of the process.

Combined footprint (align model ~1.2GB + CKIP segmenter/POS tagger
~800MB + torch overhead) needs a real memory budget: a 2–4GB Fly.io
instance (~$15–30/mo), not a minimal free-tier box.

**Why always-on rather than scale-to-zero:** two problems, not one.
First, a cold-started container has to load both multi-GB models into
memory before it can process anything — plausibly 10–30+ seconds of
"starting..." on the first request after any idle period, even with
weights already on local disk (see the Docker note below). Second, and
more subtly: Fly's autostop-when-idle judges idleness by open proxy
connections, not by whether a background task is still running. A job
processing as a fire-and-forget background task with no open HTTP
connection can look idle to Fly and get stopped mid-run, silently
killing it. Avoiding both means paying for the box even when nobody's
using it, which the cost estimate above already assumes.

## Security

Decision (explicitly revisited during design): **the pipeline stays
reachable without login**, per decision #7's "editor still works without
login" — so abuse defenses can't rely on authenticated identity. Layers:

1. **Shared secret** between Next.js and the Fly.io box (a long random
   token, stored as a Fly.io secret and a Vercel env var, never sent to
   the browser). The Fly box rejects any request missing it. This is the
   only real access control, since Vercel doesn't have fixed outbound IPs
   to allowlist at the Fly.io firewall.
2. **IP-based rate limiting** at the Next.js proxy via Upstash Redis
   (`@upstash/ratelimit`, free tier sufficient at this scale) — e.g. 3
   pipeline starts per IP per hour, tunable after real usage data.
   (Upstash is a hosted Redis — a small, fast key-value store — billed
   per-request rather than requiring its own always-on server, which is
   the point: a Vercel serverless function can't remember "how many
   requests has this IP made in the last hour" on its own, since it
   doesn't stay running between requests. Upstash is just where that
   counter lives.)
3. **Global concurrency cap** on the Fly box itself, sized to its
   RAM/CPU budget — returns 429 past that limit regardless of source IP,
   the backstop against distributed abuse that per-IP limits miss.
4. **Upload size cap** in the Next.js pipeline route, rejected before
   the body is streamed through, to prevent large-upload abuse of disk
   and bandwidth.
5. **No sensitive logging** — the Fly box must never log the OpenAI key
   or the shared secret; both are redacted from any request logging.
6. **Temp file cleanup** after every job (success, failure, or
   cancellation), mirroring `cleanup()` in today's `jobs.ts`.
7. The OpenAI key continues to flow browser → `x-openai-key` header →
   Next.js → forwarded to the Fly box for that one job only, never
   persisted server-side, per decision #8.

## Error handling

Stage-level failures keep today's shape: `{stage: "error", message,
detail}`, already rendered by the existing polling UI. New failure modes
introduced by the network hop:

- **Fly box unreachable** (mid-deploy, crashed) — the Next.js proxy
  returns a distinct "processing service unavailable, try again" rather
  than a generic 500.
- **Fly box redeployed mid-job** — job state is in-memory there too, so
  a deploy drops in-flight jobs. Same trade-off `jobs.ts` already accepts
  for local dev-server restarts; not worth solving further at this scale.

## Testing

- Existing `editor/lib/logic.test.ts` (timing-preservation tests) is
  unaffected — caption editing logic doesn't change.
- New: a test suite against the FastAPI service directly (a short sample
  clip) asserting its output JSON matches what `pipeline.py` produces
  today, so the move is provably behavior-preserving for
  `transcribe.py`/`chunker.py`'s existing logic.
- Manual end-to-end pass on the deployed app once live: real video, real
  login, compare caption quality against a local run of the current tool
  as a sanity baseline.

## Open items for the implementation plan

- Exact Upstash rate-limit thresholds (start conservative, revisit with
  real usage).
- Fly.io instance sizing — start at 2GB, watch memory headroom under a
  real job, size up if the align model’s peak usage runs close to the
  limit.
- Bake the align/CKIP model weights into the Docker image at build time:
  recommended. A Docker image is the packaged snapshot (OS, Python,
  libraries) Fly.io runs the service from; normally the ~2GB of model
  weights would only download the first time the running service needs
  them, same as the local setup today. Downloading them once during
  `docker build` instead means they're already on disk before the
  container is ever deployed — no network download in the critical path,
  consistent with staying always-on. Costs a bigger image (~2GB more)
  and a slightly slower `fly deploy`, a one-time cost per deploy, not
  something a user ever waits on. Worth confirming Fly.io's image size
  limits accommodate it.
