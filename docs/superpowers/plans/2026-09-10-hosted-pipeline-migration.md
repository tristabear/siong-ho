# Hosted Pipeline Migration Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the local-Python-subprocess pipeline with a self-hosted always-on FastAPI service on Fly.io, so the editor can be deployed to Vercel and used by people who don't have the project's Python environment installed.

**Architecture:** A new FastAPI service (`service/`) wraps the existing `transcribe.py`/`chunker.py`/`glossary.py` stage functions almost unchanged, running as one long-lived process with in-memory job state — the same `spawn one process per job` idea `jobs.ts` used, just reached over HTTP instead of `child_process.spawn`. The Next.js editor's pipeline API routes become thin proxies to it, with a shared secret, an upload size cap, and Upstash-based IP rate limiting protecting the now-public, still-anonymous-access endpoint.

**Tech Stack:** FastAPI + uvicorn (Python 3.11, reusing the existing torch/WhisperX/ckip-transformers stack), Fly.io (Docker deploy), Next.js route handlers (unchanged framework), `@upstash/ratelimit` + `@upstash/redis`.

**Spec:** [docs/superpowers/specs/2026-09-10-hosted-pipeline-migration-design.md](../specs/2026-09-10-hosted-pipeline-migration-design.md)

## Global Constraints

- The pipeline stays reachable without login (decision #7) — every abuse defense in this plan must work for anonymous requests, not rely on authenticated identity.
- The OpenAI key is BYOK and must never be persisted server-side anywhere, on either service (decision #8) — it only ever flows through as a per-request header.
- `glossary.py`'s local-file behavior is carried forward unchanged; wiring it to per-user Supabase data is explicitly out of scope for this plan.
- The Fly.io service holds no state between jobs and never talks to Supabase; only the Next.js side does.
- The frontend (`UploadPanel.tsx`, the polling logic in `page.tsx`) must not need to change — the `Job` shape (`stage`, `message`, `meta` fields, `elements`, `error`, `detail`) stays exactly what it is today.

---

## Task 1: Memoize the WhisperX align model and accept a per-request OpenAI key

**Files:**
- Modify: `transcribe.py`
- Test: `test_transcribe.py` (new, repo root)

**Interfaces:**
- Produces: `get_align_model(align_model_name: str | None) -> tuple` (new function, exported from `transcribe.py`) — later tasks call this once at service startup to warm the cache.
- Produces: `transcribe_text(audio_path: str, model: str, initial_prompt: str, api_key: str | None = None) -> str` (modified signature — `api_key` is new, defaults to `None` so existing callers are unaffected).

Today's CLI reloads the align model from disk on every invocation, which is fine for a one-shot process but wasteful for a long-lived server (see the spec's "Model loading & sizing" section). Today's `transcribe_text` also always reads `OPENAI_API_KEY` from the environment, which doesn't work once a single process serves many users with their own BYOK keys.

- [ ] **Step 1: Write the failing tests**

```python
# test_transcribe.py
from unittest.mock import MagicMock

import transcribe


def test_get_align_model_caches_by_model_name(monkeypatch):
    calls = []

    def fake_load_align_model(language_code, device, model_name):
        calls.append(model_name)
        return (MagicMock(), MagicMock())

    monkeypatch.setattr(transcribe.whisperx, "load_align_model", fake_load_align_model)
    transcribe._align_model_cache.clear()

    first = transcribe.get_align_model(None)
    second = transcribe.get_align_model(None)

    assert first is second
    assert calls == [None]  # loaded once, not twice


def test_get_align_model_caches_separately_per_override(monkeypatch):
    def fake_load_align_model(language_code, device, model_name):
        return (MagicMock(), MagicMock())

    monkeypatch.setattr(transcribe.whisperx, "load_align_model", fake_load_align_model)
    transcribe._align_model_cache.clear()

    default = transcribe.get_align_model(None)
    override = transcribe.get_align_model("some/other-checkpoint")

    assert default is not override


def test_transcribe_text_passes_explicit_api_key(monkeypatch):
    captured = {}

    class FakeCompletions:
        def create(self, **kwargs):
            return MagicMock(text="hello")

    class FakeAudio:
        transcriptions = FakeCompletions()

    class FakeClient:
        def __init__(self, api_key=None):
            captured["api_key"] = api_key
            self.audio = FakeAudio()

    monkeypatch.setattr(transcribe, "OpenAI", FakeClient)
    monkeypatch.setattr("builtins.open", lambda *a, **k: MagicMock(__enter__=lambda s: s, __exit__=lambda *a: None))

    transcribe.transcribe_text("audio.mp3", "gpt-transcribe", "prompt", api_key="sk-user-supplied")

    assert captured["api_key"] == "sk-user-supplied"
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `cd /Users/johanhsiung/caption-tool && source venv/bin/activate && python -m pytest test_transcribe.py -v`
Expected: FAIL — `get_align_model` doesn't exist yet, and `transcribe_text` doesn't accept `api_key`.

- [ ] **Step 3: Implement the minimal change**

In `transcribe.py`, replace the existing `align_words` function and `transcribe_text` function with:

```python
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
```

`OpenAI(api_key=None)` is equivalent to the SDK's own `OpenAI()` — the client falls back to the `OPENAI_API_KEY` env var whenever `api_key` isn't explicitly a string, so the CLI's existing behavior (`transcribe_text(audio_path, model, prompt)`, no `api_key`) is unchanged.

- [ ] **Step 4: Run tests to verify they pass**

Run: `python -m pytest test_transcribe.py -v`
Expected: PASS (3 tests)

- [ ] **Step 5: Run the existing test suite to confirm nothing else broke**

Run: `python -m pytest test_transcribe.py -v && cd editor && npm test`
Expected: all PASS

- [ ] **Step 6: Commit**

```bash
git add transcribe.py test_transcribe.py
git commit -m "$(cat <<'EOF'
Cache the WhisperX align model and accept a per-request OpenAI key

Needed for the upcoming always-on pipeline service: a long-lived process
would otherwise reload the align model on every job, and can't rely on a
single process-wide OPENAI_API_KEY once it's serving many users' own
BYOK keys.

Co-Authored-By: Claude Sonnet 5 <noreply@anthropic.com>
EOF
)"
```

---

## Task 2: FastAPI scaffold — shared-secret auth and health check

**Files:**
- Create: `service/__init__.py`
- Create: `service/auth.py`
- Create: `service/main.py`
- Test: `service/test_auth.py`
- Test: `service/test_main.py`
- Modify: `requirements.txt` (add `fastapi`, `uvicorn[standard]`)
- Create: `requirements-dev.txt` (add `pytest`, `httpx`)

**Interfaces:**
- Produces: `require_shared_secret(x_pipeline_secret: str = Header(default="")) -> None` in `service/auth.py` — a FastAPI dependency later endpoints attach via `dependencies=[Depends(require_shared_secret)]`.
- Produces: `app` (the FastAPI instance) in `service/main.py` — Task 3 and Task 4 add routes to this same object.
- Consumes: `get_align_model` from `transcribe.py`, `_get_ws_driver`/`_get_pos_driver` from `chunker.py` (Task 1 and existing code) — called once at startup to warm the model cache.

- [ ] **Step 1: Add the new dependencies**

```
# requirements.txt — append:

# --- service/: hosted pipeline API (see docs/superpowers/specs/2026-09-10-hosted-pipeline-migration-design.md) ---
fastapi>=0.115.0
uvicorn[standard]>=0.32.0
```

```
# requirements-dev.txt — new file
-r requirements.txt
pytest>=8.0.0
httpx>=0.27.0
```

Run: `pip install -r requirements-dev.txt`

- [ ] **Step 2: Write the failing tests**

```python
# service/__init__.py
```
(empty file, makes `service` importable as a package)

```python
# service/test_auth.py
import pytest
from fastapi import HTTPException

from service.auth import require_shared_secret


def test_rejects_missing_secret(monkeypatch):
    monkeypatch.setenv("PIPELINE_SHARED_SECRET", "correct-token")
    with pytest.raises(HTTPException) as exc:
        require_shared_secret(x_pipeline_secret="")
    assert exc.value.status_code == 401


def test_rejects_wrong_secret(monkeypatch):
    monkeypatch.setenv("PIPELINE_SHARED_SECRET", "correct-token")
    with pytest.raises(HTTPException) as exc:
        require_shared_secret(x_pipeline_secret="wrong-token")
    assert exc.value.status_code == 401


def test_accepts_correct_secret(monkeypatch):
    monkeypatch.setenv("PIPELINE_SHARED_SECRET", "correct-token")
    require_shared_secret(x_pipeline_secret="correct-token")  # must not raise


def test_rejects_everything_when_unconfigured(monkeypatch):
    monkeypatch.delenv("PIPELINE_SHARED_SECRET", raising=False)
    with pytest.raises(HTTPException) as exc:
        require_shared_secret(x_pipeline_secret="anything")
    assert exc.value.status_code == 401
```

```python
# service/test_main.py
from fastapi.testclient import TestClient

import service.main as main_module


def _client(monkeypatch) -> TestClient:
    # The real model loaders are slow and need downloaded weights; the
    # startup/health-check test only needs to prove wiring, not real ML.
    monkeypatch.setattr(main_module, "get_align_model", lambda name: None)
    monkeypatch.setattr(main_module, "_get_ws_driver", lambda: None)
    monkeypatch.setattr(main_module, "_get_pos_driver", lambda: None)
    return TestClient(main_module.app)


def test_health_check_does_not_require_auth(monkeypatch):
    with _client(monkeypatch) as client:
        response = client.get("/health")
    assert response.status_code == 200
    assert response.json() == {"ok": True}
```

- [ ] **Step 3: Run tests to verify they fail**

Run: `python -m pytest service/ -v`
Expected: FAIL — `service.auth` and `service.main` don't exist yet.

- [ ] **Step 4: Implement**

```python
# service/auth.py
import hmac
import os

from fastapi import Header, HTTPException


def require_shared_secret(x_pipeline_secret: str = Header(default="")) -> None:
    """Only the Next.js editor should ever be able to reach this service —
    it has no other access control, since the alternative (allowlisting
    Vercel's outbound IPs) isn't reliable on a normal Vercel plan. See the
    Security section of the design spec."""
    expected = os.environ.get("PIPELINE_SHARED_SECRET", "")
    if not expected or not hmac.compare_digest(x_pipeline_secret, expected):
        raise HTTPException(status_code=401, detail="Unauthorized")
```

```python
# service/main.py
import asyncio
from contextlib import asynccontextmanager

from fastapi import FastAPI

from chunker import _get_pos_driver, _get_ws_driver
from transcribe import get_align_model


@asynccontextmanager
async def lifespan(app: FastAPI):
    # Load both heavy models once before accepting traffic, rather than
    # making whichever request happens to arrive first pay for it.
    await asyncio.to_thread(get_align_model, None)
    await asyncio.to_thread(_get_ws_driver)
    await asyncio.to_thread(_get_pos_driver)
    yield


app = FastAPI(lifespan=lifespan)


@app.get("/health")
async def health() -> dict:
    return {"ok": True}
```

- [ ] **Step 5: Run tests to verify they pass**

Run: `python -m pytest service/ -v`
Expected: PASS (5 tests)

- [ ] **Step 6: Commit**

```bash
git add service/__init__.py service/auth.py service/main.py service/test_auth.py service/test_main.py requirements.txt requirements-dev.txt
git commit -m "$(cat <<'EOF'
Scaffold the FastAPI pipeline service with shared-secret auth

First piece of the hosted-pipeline migration: an always-on service that
will replace the local Python subprocess jobs.ts spawns today. This
commit is just the skeleton — health check, startup model warmup, and
the auth dependency every real endpoint will require.

Co-Authored-By: Claude Sonnet 5 <noreply@anthropic.com>
EOF
)"
```

---

## Task 3: Job store and POST /jobs — wire the real pipeline stages

**Files:**
- Create: `service/jobs.py`
- Modify: `service/main.py` (add `POST /jobs`, `GET /jobs/{id}`)
- Test: `service/test_jobs.py`

**Interfaces:**
- Consumes: `get_align_model` (Task 1), `app`, `lifespan` (Task 2).
- Produces: `class Job` with `.to_dict() -> dict` (`id`, `stage`, `message`, `fileName`, `hasAudio`, plus `elements`/`error`/`detail` when present, plus any `meta` keys) in `service/jobs.py` — matches the shape `editor/lib/server/jobs.ts`'s `Job` type already returns today.
- Produces: `class JobStore` with `.start(video_path: Path, work_dir: Path, file_name: str, openai_api_key: str, max_chars_per_line: int, lines_per_element: int) -> Job`, `.get(job_id: str) -> Job | None`, `.cancel(job_id: str) -> bool`, `.active_count() -> int` in `service/jobs.py`. Task 4 uses `.cancel()`; `main.py` uses `.start()` and `.get()`.
- Produces: `class CapacityError(Exception)` — raised by `.start()` when `MAX_CONCURRENT_JOBS` is already running; `main.py` maps it to an HTTP 429.
- Produces: `job_store` — the module-level `JobStore()` singleton both `main.py` and tests use.

- [ ] **Step 1: Write the failing tests**

```python
# service/test_jobs.py
import asyncio
from pathlib import Path

import pytest

import service.jobs as jobs_module
from service.jobs import CapacityError, JobStore


@pytest.fixture
def store(monkeypatch, tmp_path):
    # Replace the heavy pipeline stages with fast, deterministic fakes so
    # this test proves the *orchestration* (stage order, job shape,
    # concurrency), not the ML itself — that's covered by a manual
    # real-clip run before each deploy (see the spec's Testing section).
    monkeypatch.setattr(jobs_module, "extract_audio", lambda video, out: Path(out).write_bytes(b"fake"))
    monkeypatch.setattr(jobs_module, "get_duration_seconds", lambda audio: 12.5)
    monkeypatch.setattr(jobs_module, "transcribe_text", lambda audio, model, prompt, api_key: "你好世界")
    monkeypatch.setattr(
        jobs_module, "align_words", lambda audio, text, duration, model_name: [
            {"word": ch, "start": i * 0.1, "end": i * 0.1 + 0.1} for i, ch in enumerate(text)
        ],
    )
    monkeypatch.setattr(jobs_module, "load_glossary", lambda: {})
    monkeypatch.setattr(jobs_module, "apply_glossary", lambda transcript, glossary: transcript)
    monkeypatch.setattr(
        jobs_module, "chunk_transcript", lambda transcript, max_chars_per_line, lines_per_element, break_strategy:
        [{"lines": [transcript["text"]], "start": 0.0, "end": 1.0}],
    )
    return JobStore()


async def _await_done(store: JobStore, job_id: str, timeout: float = 2.0):
    job = store.get(job_id)
    async with asyncio.timeout(timeout):
        while job.stage not in ("done", "error", "cancelled"):
            await asyncio.sleep(0.01)
    return job


@pytest.mark.asyncio
async def test_job_runs_stages_to_completion(store, tmp_path):
    video_path = tmp_path / "input.mp4"
    video_path.write_bytes(b"fake video")
    work_dir = tmp_path

    job = store.start(
        video_path=video_path,
        work_dir=work_dir,
        file_name="my-video",
        openai_api_key="sk-test",
        max_chars_per_line=6,
        lines_per_element=2,
    )

    finished = await _await_done(store, job.id)

    assert finished.stage == "done"
    assert finished.elements == [{"lines": ["你好世界"], "start": 0.0, "end": 1.0}]
    result = finished.to_dict()
    assert result["fileName"] == "my-video"
    assert result["hasAudio"] is True


@pytest.mark.asyncio
async def test_job_reports_stage_errors(store, tmp_path, monkeypatch):
    monkeypatch.setattr(jobs_module, "transcribe_text", lambda *a, **k: (_ for _ in ()).throw(RuntimeError("boom")))
    video_path = tmp_path / "input.mp4"
    video_path.write_bytes(b"fake video")

    job = store.start(
        video_path=video_path, work_dir=tmp_path, file_name="x",
        openai_api_key="sk-test", max_chars_per_line=6, lines_per_element=2,
    )
    finished = await _await_done(store, job.id)

    assert finished.stage == "error"
    assert finished.error == "boom"


@pytest.mark.asyncio
async def test_capacity_error_past_the_concurrency_cap(store, tmp_path, monkeypatch):
    monkeypatch.setattr(jobs_module, "MAX_CONCURRENT_JOBS", 1)
    video_path = tmp_path / "input.mp4"
    video_path.write_bytes(b"fake video")

    store.start(
        video_path=video_path, work_dir=tmp_path, file_name="a",
        openai_api_key="sk-test", max_chars_per_line=6, lines_per_element=2,
    )
    with pytest.raises(CapacityError):
        store.start(
            video_path=video_path, work_dir=tmp_path, file_name="b",
            openai_api_key="sk-test", max_chars_per_line=6, lines_per_element=2,
        )
```

Add `pytest-asyncio>=0.24.0` to `requirements-dev.txt`, and a `service/pytest.ini`:
```ini
[pytest]
asyncio_mode = auto
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `pip install -r requirements-dev.txt && python -m pytest service/test_jobs.py -v`
Expected: FAIL — `service.jobs` doesn't exist yet.

- [ ] **Step 3: Implement**

```python
# service/jobs.py
"""In-memory job registry for the always-on pipeline service. Mirrors the
Job/Stage contract editor/lib/server/jobs.ts exposed when the pipeline ran
as a local subprocess, so the frontend's polling logic needs no changes."""
import asyncio
import shutil
import time
import traceback
import uuid
from pathlib import Path
from typing import Optional

from chunker import DEFAULT_BREAK_STRATEGY, chunk_transcript
from glossary import apply_glossary, load_glossary
from transcribe import (
    DEFAULT_TRANSCRIPTION_MODEL,
    LANGUAGE,
    align_words,
    build_initial_prompt,
    extract_audio,
    get_duration_seconds,
    transcribe_text,
)

MAX_CONCURRENT_JOBS = 3


class CapacityError(Exception):
    """Raised when the service is already running MAX_CONCURRENT_JOBS —
    the backstop against abuse that per-IP rate limiting (enforced on the
    Next.js side) can't catch on its own, since it only sees one IP at a
    time."""


class Job:
    def __init__(self, job_id: str, file_name: str, work_dir: Path):
        self.id = job_id
        self.file_name = file_name
        self.work_dir = work_dir
        self.stage = "queued"
        self.message = "Starting"
        self.meta: dict = {}
        self.elements: Optional[list] = None
        self.error: Optional[str] = None
        self.detail: Optional[str] = None
        self.audio_path: Optional[Path] = None
        self.updated_at = time.time()
        self.task: Optional[asyncio.Task] = None

    def to_dict(self) -> dict:
        out = {
            "id": self.id,
            "stage": self.stage,
            "message": self.message,
            "fileName": self.file_name,
            "hasAudio": self.audio_path is not None,
            **self.meta,
        }
        if self.elements is not None:
            out["elements"] = self.elements
        if self.error:
            out["error"] = self.error
        if self.detail:
            out["detail"] = self.detail
        return out


class JobStore:
    # How many finished jobs keep their audio around, mirroring the
    # MAX_KEPT_JOBS pruning editor/lib/server/jobs.ts did today — without
    # this, a long-lived process would accumulate one audio.mp3 per job
    # forever.
    MAX_KEPT_JOBS = 2

    def __init__(self):
        self._jobs: dict[str, Job] = {}
        self._active = 0

    def active_count(self) -> int:
        return self._active

    def get(self, job_id: str) -> Optional[Job]:
        return self._jobs.get(job_id)

    def start(
        self,
        video_path: Path,
        work_dir: Path,
        file_name: str,
        openai_api_key: str,
        max_chars_per_line: int,
        lines_per_element: int,
    ) -> Job:
        if self._active >= MAX_CONCURRENT_JOBS:
            raise CapacityError()

        job = Job(str(uuid.uuid4()), file_name, work_dir)
        self._jobs[job.id] = job
        self._active += 1
        self._prune_old_jobs(keep_id=job.id)
        job.task = asyncio.create_task(
            self._run(job, video_path, openai_api_key, max_chars_per_line, lines_per_element)
        )
        return job

    def _prune_old_jobs(self, keep_id: str) -> None:
        finished = sorted(
            (j for j in self._jobs.values() if j.id != keep_id and (not j.task or j.task.done())),
            key=lambda j: j.updated_at,
            reverse=True,
        )
        for job in finished[self.MAX_KEPT_JOBS :]:
            shutil.rmtree(job.work_dir, ignore_errors=True)
            del self._jobs[job.id]

    def cancel(self, job_id: str) -> bool:
        job = self._jobs.get(job_id)
        if not job or not job.task or job.task.done():
            return False
        job.task.cancel()
        return True

    async def _run(
        self,
        job: Job,
        video_path: Path,
        openai_api_key: str,
        max_chars_per_line: int,
        lines_per_element: int,
    ) -> None:
        audio_path = job.work_dir / "audio.mp3"
        try:
            glossary = load_glossary()

            job.stage, job.message = "audio", "Extracting audio"
            await asyncio.to_thread(extract_audio, str(video_path), str(audio_path))
            duration = await asyncio.to_thread(get_duration_seconds, str(audio_path))
            job.meta["duration"] = duration

            job.stage, job.message = "transcribe", "Transcribing speech"
            text = await asyncio.to_thread(
                transcribe_text,
                str(audio_path),
                DEFAULT_TRANSCRIPTION_MODEL,
                build_initial_prompt(glossary),
                openai_api_key,
            )

            job.stage, job.message = "align", "Aligning word timestamps"
            words = await asyncio.to_thread(align_words, str(audio_path), text, duration, None)

            job.stage, job.message = "glossary", "Applying glossary corrections"
            transcript = apply_glossary({"language": LANGUAGE, "text": text, "words": words}, glossary)

            job.stage, job.message = "chunk", "Grouping into captions"
            elements = await asyncio.to_thread(
                chunk_transcript, transcript, max_chars_per_line, lines_per_element, DEFAULT_BREAK_STRATEGY
            )

            job.elements = elements
            job.audio_path = audio_path
            job.stage, job.message = "done", "Finished"

        except asyncio.CancelledError:
            job.stage, job.message = "cancelled", "Cancelled"
            raise
        except Exception as exc:
            job.stage = "error"
            job.error = str(exc) or exc.__class__.__name__
            job.detail = traceback.format_exc()
        finally:
            self._active -= 1
            job.updated_at = time.time()
            # The video is never needed again once processing ends, success
            # or not. Audio is only worth keeping for a job that actually
            # finished — an error or cancellation has nothing to play back,
            # so the whole work dir goes; a "done" job's work dir survives
            # until _prune_old_jobs cleans it up on some later job's start.
            if job.stage == "done":
                video_path.unlink(missing_ok=True)
            else:
                shutil.rmtree(job.work_dir, ignore_errors=True)


job_store = JobStore()
```

Add to `service/main.py` (imports at top, routes at bottom):

```python
import tempfile
from pathlib import Path

from fastapi import Depends, HTTPException, Request
from fastapi.responses import JSONResponse

from service.auth import require_shared_secret
from service.jobs import CapacityError, job_store

ALLOWED_EXTENSIONS = {
    ".mov", ".mp4", ".m4v", ".avi", ".mkv", ".webm", ".mpg", ".mpeg",
    ".mp3", ".m4a", ".wav", ".aac", ".flac", ".ogg",
}
MAX_UPLOAD_BYTES = 500 * 1024 * 1024


def _safe_extension(name: str) -> str:
    ext = Path(name).suffix.lower()
    return ext if ext in ALLOWED_EXTENSIONS else ".mp4"


@app.post("/jobs", dependencies=[Depends(require_shared_secret)])
async def start_job(
    request: Request,
    filename: str = "video",
    maxCharsPerLine: int = 6,
    linesPerElement: int = 2,
):
    openai_key = request.headers.get("x-openai-key", "")
    if not openai_key:
        raise HTTPException(status_code=400, detail="Missing x-openai-key header.")

    content_length = request.headers.get("content-length")
    if content_length and int(content_length) > MAX_UPLOAD_BYTES:
        raise HTTPException(status_code=413, detail="File too large.")

    work_dir = Path(tempfile.mkdtemp(prefix="caption-tool-"))
    video_path = work_dir / f"input{_safe_extension(filename)}"

    size = 0
    with open(video_path, "wb") as f:
        async for chunk in request.stream():
            size += len(chunk)
            if size > MAX_UPLOAD_BYTES:
                video_path.unlink(missing_ok=True)
                raise HTTPException(status_code=413, detail="File too large.")
            f.write(chunk)

    try:
        job = job_store.start(
            video_path=video_path,
            work_dir=work_dir,
            file_name=Path(filename).stem or "captions",
            openai_api_key=openai_key,
            max_chars_per_line=max(1, min(40, maxCharsPerLine)),
            lines_per_element=max(1, min(6, linesPerElement)),
        )
    except CapacityError:
        raise HTTPException(status_code=429, detail="Busy processing other videos — try again shortly.")

    return JSONResponse({"jobId": job.id, "stage": job.stage}, status_code=202)


@app.get("/jobs/{job_id}", dependencies=[Depends(require_shared_secret)])
async def get_job(job_id: str):
    job = job_store.get(job_id)
    if not job:
        raise HTTPException(status_code=404, detail="That job is no longer available.")
    return job.to_dict()
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `python -m pytest service/test_jobs.py -v`
Expected: PASS (3 tests)

- [ ] **Step 5: Run the full Python test suite**

Run: `python -m pytest -v`
Expected: all PASS

- [ ] **Step 6: Commit**

```bash
git add service/jobs.py service/main.py service/test_jobs.py requirements-dev.txt service/pytest.ini
git commit -m "$(cat <<'EOF'
Wire the real pipeline stages into POST /jobs and GET /jobs/{id}

JobStore runs the same audio→transcribe→align→glossary→chunk sequence
pipeline.py's CLI does today, as a background asyncio task per job, with
a concurrency cap as the backstop against abuse that per-IP rate
limiting (Next.js side) can't see on its own.

Co-Authored-By: Claude Sonnet 5 <noreply@anthropic.com>
EOF
)"
```

---

## Task 4: Audio playback and job cancellation endpoints

**Files:**
- Modify: `service/main.py` (add `GET /jobs/{id}/audio`, `DELETE /jobs/{id}`)
- Test: `service/test_main.py`

**Interfaces:**
- Consumes: `Job.audio_path`, `JobStore.cancel()` (Task 3).

- [ ] **Step 1: Write the failing tests**

Append to `service/test_main.py`:

```python
from service.jobs import Job, job_store


def test_audio_endpoint_supports_range_requests(monkeypatch, tmp_path):
    audio_bytes = b"0123456789"
    audio_path = tmp_path / "audio.mp3"
    audio_path.write_bytes(audio_bytes)

    job = Job("test-job", "clip", tmp_path)
    job.audio_path = audio_path
    job_store._jobs["test-job"] = job

    with _client(monkeypatch) as client:
        full = client.get(
            "/jobs/test-job/audio", headers={"x-pipeline-secret": "secret"}
        )
        ranged = client.get(
            "/jobs/test-job/audio",
            headers={"x-pipeline-secret": "secret", "range": "bytes=2-5"},
        )

    assert full.status_code == 200
    assert full.content == audio_bytes
    assert ranged.status_code == 206
    assert ranged.content == audio_bytes[2:6]
    assert ranged.headers["content-range"] == "bytes 2-5/10"


def test_audio_endpoint_404s_with_no_audio(monkeypatch):
    with _client(monkeypatch) as client:
        response = client.get(
            "/jobs/does-not-exist/audio", headers={"x-pipeline-secret": "secret"}
        )
    assert response.status_code == 404


@pytest.mark.asyncio
async def test_cancel_endpoint(monkeypatch, tmp_path):
    # Needs a real running event loop to create the task on, and a client
    # that shares that same loop — the sync TestClient runs the ASGI app
    # on its own internal loop, which would make job.task.cancel() act on
    # a task from a different loop than the one handling the request.
    import asyncio

    import httpx

    monkeypatch.setenv("PIPELINE_SHARED_SECRET", "secret")
    monkeypatch.setattr(main_module, "get_align_model", lambda name: None)
    monkeypatch.setattr(main_module, "_get_ws_driver", lambda: None)
    monkeypatch.setattr(main_module, "_get_pos_driver", lambda: None)

    async def never_finishes():
        await asyncio.sleep(10)

    job = Job("cancel-me", "clip", tmp_path)
    job.task = asyncio.create_task(never_finishes())
    job_store._jobs["cancel-me"] = job

    transport = httpx.ASGITransport(app=main_module.app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        response = await client.delete("/jobs/cancel-me", headers={"x-pipeline-secret": "secret"})

    assert response.status_code == 200
    assert response.json() == {"cancelled": True}
```

Update `_client` in `service/test_main.py` to also set the shared secret:

```python
def _client(monkeypatch) -> TestClient:
    monkeypatch.setenv("PIPELINE_SHARED_SECRET", "secret")
    monkeypatch.setattr(main_module, "get_align_model", lambda name: None)
    monkeypatch.setattr(main_module, "_get_ws_driver", lambda: None)
    monkeypatch.setattr(main_module, "_get_pos_driver", lambda: None)
    return TestClient(main_module.app)
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `python -m pytest service/test_main.py -v`
Expected: FAIL — no `/jobs/{id}/audio` or `DELETE /jobs/{id}` route yet.

- [ ] **Step 3: Implement**

Append to `service/main.py`:

```python
import re

from fastapi import Response


@app.get("/jobs/{job_id}/audio", dependencies=[Depends(require_shared_secret)])
async def job_audio(job_id: str, request: Request):
    job = job_store.get(job_id)
    if not job or not job.audio_path or not job.audio_path.exists():
        raise HTTPException(status_code=404, detail="No audio available.")

    size = job.audio_path.stat().st_size
    range_header = request.headers.get("range")
    if not range_header:
        return Response(
            content=job.audio_path.read_bytes(),
            media_type="audio/mpeg",
            headers={"Accept-Ranges": "bytes", "Cache-Control": "no-store"},
        )

    match = re.match(r"bytes=(\d*)-(\d*)", range_header.strip())
    if not match:
        raise HTTPException(status_code=416, detail="Invalid range")
    start = int(match.group(1)) if match.group(1) else 0
    end = min(int(match.group(2)), size - 1) if match.group(2) else size - 1
    if start >= size or end < start:
        raise HTTPException(status_code=416, detail="Invalid range")

    with open(job.audio_path, "rb") as f:
        f.seek(start)
        data = f.read(end - start + 1)

    return Response(
        content=data,
        status_code=206,
        media_type="audio/mpeg",
        headers={
            "Accept-Ranges": "bytes",
            "Cache-Control": "no-store",
            "Content-Range": f"bytes {start}-{end}/{size}",
        },
    )


@app.delete("/jobs/{job_id}", dependencies=[Depends(require_shared_secret)])
async def cancel_job(job_id: str):
    return {"cancelled": job_store.cancel(job_id)}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `python -m pytest service/test_main.py -v`
Expected: PASS

- [ ] **Step 5: Run the full Python test suite**

Run: `python -m pytest -v`
Expected: all PASS

- [ ] **Step 6: Commit**

```bash
git add service/main.py service/test_main.py
git commit -m "$(cat <<'EOF'
Add audio playback and job cancellation to the pipeline service

Completes the API surface editor/lib/server/jobs.ts exposed today
(GET .../audio with range support, DELETE to cancel), so the Next.js
proxy layer has a 1:1 replacement to call.

Co-Authored-By: Claude Sonnet 5 <noreply@anthropic.com>
EOF
)"
```

---

## Task 5: No-sensitive-logging check

**Files:**
- Test: `service/test_no_sensitive_logging.py`

**Interfaces:**
- Consumes: `app` (Task 2), the `/jobs` and `/jobs/{id}/audio` endpoints (Tasks 3–4).

The spec's Security section requires the OpenAI key and the shared secret to never be logged. Rather than trust that by convention, assert it: capture everything written to stdout/stderr during a request that carries both secrets, and fail the build if either value shows up.

- [ ] **Step 1: Write the failing test**

```python
# service/test_no_sensitive_logging.py
from service.test_main import _client  # reuses the monkeypatched-models client


def test_secrets_never_appear_in_logs(monkeypatch, capsys):
    with _client(monkeypatch) as client:
        client.get(
            "/jobs/does-not-exist",
            headers={
                "x-pipeline-secret": "secret",
                "x-openai-key": "sk-should-never-be-logged",
            },
        )

    captured = capsys.readouterr()
    combined = captured.out + captured.err
    assert "secret" not in combined
    assert "sk-should-never-be-logged" not in combined
```

`_client` (defined in Task 4) already sets `PIPELINE_SHARED_SECRET=secret` and stubs out the model loaders, so this reuses the same fixture instead of duplicating its setup.

- [ ] **Step 2: Run the test**

Run: `python -m pytest service/test_no_sensitive_logging.py -v`
Expected: PASS today already, since nothing in `service/` currently logs headers — this test exists to catch a future regression (e.g. someone adding a debug `print(request.headers)`), not to fix anything now.

- [ ] **Step 3: Commit**

```bash
git add service/test_no_sensitive_logging.py
git commit -m "$(cat <<'EOF'
Add a regression test guarding against logging the OpenAI key or shared secret

Co-Authored-By: Claude Sonnet 5 <noreply@anthropic.com>
EOF
)"
```

---

## Task 6: Dockerfile, fly.toml, and deploy to Fly.io

**Files:**
- Create: `Dockerfile` (repo root)
- Create: `fly.toml` (repo root)
- Create: `.dockerignore` (repo root)

**Interfaces:**
- Consumes: `requirements.txt` (Task 2), `service/main.py` (`app`), `transcribe.py`/`chunker.py`/`glossary.py` (all unchanged except Task 1).

This task's "test" is a live deploy check rather than pytest — there's no meaningful way to unit-test a Dockerfile.

- [ ] **Step 1: Write the Dockerfile**

```dockerfile
# Dockerfile
FROM python:3.11-slim

RUN apt-get update && apt-get install -y --no-install-recommends ffmpeg \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt

COPY transcribe.py chunker.py glossary.py ./
COPY service/ ./service/

# Bake the align/CKIP model weights into the image at build time, so the
# running container never downloads them on the critical path of a
# request. See "Docker image baked at build time" in the design spec.
RUN python -c "from transcribe import get_align_model; get_align_model(None)"
RUN python -c "from chunker import _get_ws_driver, _get_pos_driver; _get_ws_driver(); _get_pos_driver()"

EXPOSE 8080
CMD ["uvicorn", "service.main:app", "--host", "0.0.0.0", "--port", "8080"]
```

```
# .dockerignore
venv/
venv311/
__pycache__/
*.pyc
node_modules/
editor/
.git/
docs/
```

- [ ] **Step 2: Write fly.toml**

```toml
# fly.toml
app = "caption-tool-pipeline"
primary_region = "sjc"

[build]

[http_service]
internal_port = 8080
force_https = true
auto_stop_machines = false
auto_start_machines = true
min_machines_running = 1

[[vm]]
memory = "4gb"
cpu_kind = "shared"
cpus = 2
```

`auto_stop_machines = false` and `min_machines_running = 1` keep this always-on, per the spec's rationale (cold-start latency, and Fly's idle-detection killing background jobs).

- [ ] **Step 3: Create the Fly app and set the shared secret**

Run (from the repo root, requires the `fly` CLI and a Fly.io account):
```bash
fly launch --no-deploy --copy-config
fly secrets set PIPELINE_SHARED_SECRET="$(openssl rand -hex 32)"
```
Save the generated secret — you'll need the same value as `PIPELINE_SHARED_SECRET` on the Vercel side in Task 7.

- [ ] **Step 4: Deploy**

Run: `fly deploy`
Expected: build succeeds, machine reports healthy.

- [ ] **Step 5: Verify the live deploy**

Run: `curl https://caption-tool-pipeline.fly.dev/health`
Expected: `{"ok":true}`

Run: `curl -X POST https://caption-tool-pipeline.fly.dev/jobs`
Expected: `{"detail":"Unauthorized"}` with a 401 — confirms the shared secret is actually being enforced on the live deploy, not just in tests.

- [ ] **Step 6: Commit**

```bash
git add Dockerfile fly.toml .dockerignore
git commit -m "$(cat <<'EOF'
Add Dockerfile and fly.toml for the pipeline service

Deployed to Fly.io as an always-on service (see the design spec for why
not scale-to-zero). Model weights are baked into the image at build
time so a cold container never downloads them on a request's critical
path.

Co-Authored-By: Claude Sonnet 5 <noreply@anthropic.com>
EOF
)"
```

---

## Task 7: Next.js — pipeline-client.ts and the upload route

**Files:**
- Create: `editor/lib/server/pipeline-client.ts`
- Modify: `editor/app/api/pipeline/route.ts`
- Delete: `editor/lib/server/jobs.ts`

**Interfaces:**
- Produces: `startPipelineJob(body, contentLength, params, openaiApiKey) -> Promise<{jobId: string; stage: string}>`, `getPipelineJob(jobId) -> Promise<unknown | null>`, `cancelPipelineJob(jobId) -> Promise<boolean>`, `fetchPipelineAudio(jobId, rangeHeader) -> Promise<Response>`, `class PipelineServiceError extends Error { status: number }` in `editor/lib/server/pipeline-client.ts` — Task 8 uses `getPipelineJob`, `cancelPipelineJob`, `fetchPipelineAudio`.
- Consumes: `POST /jobs`, `GET /jobs/{id}`, `DELETE /jobs/{id}`, `GET /jobs/{id}/audio` (Tasks 3–4, now live on Fly.io per Task 6).

This is the first task with no meaningful pure-unit test (it's a thin network proxy) — verification is a manual end-to-end upload against the real Fly.io service deployed in Task 6.

- [ ] **Step 1: Write pipeline-client.ts**

```typescript
// editor/lib/server/pipeline-client.ts
import "server-only";

export class PipelineServiceError extends Error {
  status: number;
  constructor(message: string, status: number) {
    super(message);
    this.status = status;
  }
}

function requireConfig(): { url: string; secret: string } {
  const url = process.env.PIPELINE_SERVICE_URL;
  const secret = process.env.PIPELINE_SHARED_SECRET;
  if (!url || !secret) {
    throw new PipelineServiceError(
      "Pipeline service is not configured. Set PIPELINE_SERVICE_URL and PIPELINE_SHARED_SECRET.",
      500
    );
  }
  return { url, secret };
}

async function callService(path: string, init: RequestInit): Promise<Response> {
  const { url, secret } = requireConfig();
  try {
    return await fetch(`${url}${path}`, {
      ...init,
      headers: { ...init.headers, "x-pipeline-secret": secret },
    });
  } catch {
    throw new PipelineServiceError("Processing service unavailable. Try again shortly.", 502);
  }
}

export async function startPipelineJob(
  body: ReadableStream,
  contentLength: number,
  params: { filename: string; maxCharsPerLine: number; linesPerElement: number },
  openaiApiKey: string
): Promise<{ jobId: string; stage: string }> {
  const search = new URLSearchParams({
    filename: params.filename,
    maxCharsPerLine: String(params.maxCharsPerLine),
    linesPerElement: String(params.linesPerElement),
  });
  const response = await callService(`/jobs?${search}`, {
    method: "POST",
    // Node's fetch requires `duplex` to send a streamed (non-buffered) body.
    // @ts-expect-error -- not yet in the lib.dom.d.ts RequestInit type
    duplex: "half",
    body,
    headers: {
      "x-openai-key": openaiApiKey,
      "content-length": String(contentLength),
    },
  });
  if (!response.ok) {
    const detail = await response.json().catch(() => ({}));
    throw new PipelineServiceError(detail.detail ?? "Could not start the job.", response.status);
  }
  return response.json();
}

export async function getPipelineJob(jobId: string): Promise<unknown | null> {
  const response = await callService(`/jobs/${jobId}`, { method: "GET" });
  if (response.status === 404) return null;
  if (!response.ok) throw new PipelineServiceError("Could not reach the processing service.", 502);
  return response.json();
}

export async function cancelPipelineJob(jobId: string): Promise<boolean> {
  const response = await callService(`/jobs/${jobId}`, { method: "DELETE" });
  if (!response.ok) return false;
  const data = await response.json();
  return Boolean(data.cancelled);
}

export async function fetchPipelineAudio(jobId: string, rangeHeader: string | null): Promise<Response> {
  return callService(`/jobs/${jobId}/audio`, {
    method: "GET",
    headers: rangeHeader ? { range: rangeHeader } : {},
  });
}
```

- [ ] **Step 2: Rewrite the upload route**

```typescript
// editor/app/api/pipeline/route.ts
import { PipelineServiceError, startPipelineJob } from "@/lib/server/pipeline-client";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

const MAX_UPLOAD_BYTES = 500 * 1024 * 1024;

function clampInt(value: string | null, fallback: number, min: number, max: number): number {
  const parsed = Number(value);
  if (!Number.isFinite(parsed)) return fallback;
  return Math.min(max, Math.max(min, Math.round(parsed)));
}

export async function POST(request: Request) {
  if (!request.body) {
    return Response.json({ error: "No file was uploaded." }, { status: 400 });
  }

  const contentLength = Number(request.headers.get("content-length") ?? "0");
  if (!contentLength || contentLength > MAX_UPLOAD_BYTES) {
    return Response.json({ error: "File is missing or too large (max 500MB)." }, { status: 413 });
  }

  const openaiApiKey = request.headers.get("x-openai-key");
  if (!openaiApiKey) {
    return Response.json({ error: "Missing OpenAI API key." }, { status: 400 });
  }

  const url = new URL(request.url);
  const rawName = url.searchParams.get("filename") ?? "video";
  const filename = rawName.slice(0, 200) || "video";
  const maxCharsPerLine = clampInt(url.searchParams.get("maxCharsPerLine"), 6, 1, 40);
  const linesPerElement = clampInt(url.searchParams.get("linesPerElement"), 2, 1, 6);

  try {
    const job = await startPipelineJob(
      request.body,
      contentLength,
      { filename, maxCharsPerLine, linesPerElement },
      openaiApiKey
    );
    return Response.json(job, { status: 202 });
  } catch (err) {
    if (err instanceof PipelineServiceError) {
      return Response.json({ error: err.message }, { status: err.status });
    }
    throw err;
  }
}
```

- [ ] **Step 3: Delete the old subprocess-based job runner**

Run: `rm editor/lib/server/jobs.ts`

- [ ] **Step 4: Type-check**

Run: `cd editor && npx tsc --noEmit`
Expected: fails on the two remaining route files still importing `@/lib/server/jobs` — that's Task 8. Confirm the *only* errors are in `app/api/pipeline/[jobId]/route.ts` and `app/api/pipeline/[jobId]/audio/route.ts`.

- [ ] **Step 5: Commit**

```bash
git add editor/lib/server/pipeline-client.ts editor/app/api/pipeline/route.ts
git rm editor/lib/server/jobs.ts
git commit -m "$(cat <<'EOF'
Replace the local-subprocess pipeline runner with a Fly.io service proxy

editor/app/api/pipeline/route.ts now streams the upload straight through
to the hosted pipeline service instead of writing it to a local temp
file and spawning Python. jobs.ts is gone — pipeline-client.ts is its
replacement, minus any local Python/venv assumptions.

Co-Authored-By: Claude Sonnet 5 <noreply@anthropic.com>
EOF
)"
```

---

## Task 8: Next.js — proxy the status, cancel, and audio routes

**Files:**
- Modify: `editor/app/api/pipeline/[jobId]/route.ts`
- Modify: `editor/app/api/pipeline/[jobId]/audio/route.ts`

**Interfaces:**
- Consumes: `getPipelineJob`, `cancelPipelineJob`, `fetchPipelineAudio`, `PipelineServiceError` (Task 7).

- [ ] **Step 1: Rewrite the status/cancel route**

```typescript
// editor/app/api/pipeline/[jobId]/route.ts
import { cancelPipelineJob, getPipelineJob, PipelineServiceError } from "@/lib/server/pipeline-client";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

type Context = { params: Promise<{ jobId: string }> };

export async function GET(_request: Request, { params }: Context) {
  const { jobId } = await params;
  try {
    const job = await getPipelineJob(jobId);
    if (!job) {
      return Response.json({ error: "That job is no longer available." }, { status: 404 });
    }
    return Response.json(job);
  } catch (err) {
    if (err instanceof PipelineServiceError) {
      return Response.json({ error: err.message }, { status: err.status });
    }
    throw err;
  }
}

export async function DELETE(_request: Request, { params }: Context) {
  const { jobId } = await params;
  const cancelled = await cancelPipelineJob(jobId);
  return Response.json({ cancelled });
}
```

- [ ] **Step 2: Rewrite the audio route**

```typescript
// editor/app/api/pipeline/[jobId]/audio/route.ts
import { fetchPipelineAudio } from "@/lib/server/pipeline-client";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

type Context = { params: Promise<{ jobId: string }> };

export async function GET(request: Request, { params }: Context) {
  const { jobId } = await params;
  const range = request.headers.get("range");
  const upstream = await fetchPipelineAudio(jobId, range);

  if (upstream.status === 404) {
    return Response.json({ error: "沒有可播放的音訊。" }, { status: 404 });
  }
  if (!upstream.ok && upstream.status !== 206) {
    return Response.json({ error: "Processing service unavailable." }, { status: 502 });
  }

  return new Response(upstream.body, { status: upstream.status, headers: upstream.headers });
}
```

- [ ] **Step 3: Type-check**

Run: `cd editor && npx tsc --noEmit`
Expected: no errors.

- [ ] **Step 4: Manual end-to-end check against the live Fly.io service**

Add to `editor/.env.local` (values from Task 6's `fly secrets set` output and the Fly app URL):
```
PIPELINE_SERVICE_URL=https://caption-tool-pipeline.fly.dev
PIPELINE_SHARED_SECRET=<the value you generated in Task 6>
```

Run: `npm run dev`, then upload a real short video through the app in the browser. Confirm the progress UI advances through the same stages it did locally, and that the caption editor opens with real elements and playable audio.

- [ ] **Step 5: Commit**

```bash
git add editor/app/api/pipeline/[jobId]/route.ts editor/app/api/pipeline/[jobId]/audio/route.ts
git commit -m "$(cat <<'EOF'
Proxy job status, cancellation, and audio playback to the Fly.io service

Completes the route migration started in the previous commit — every
editor/app/api/pipeline/* route now talks to the hosted service instead
of local job state. Frontend polling logic (UploadPanel.tsx, page.tsx)
needed no changes, since the Job shape is unchanged.

Co-Authored-By: Claude Sonnet 5 <noreply@anthropic.com>
EOF
)"
```

---

## Task 9: IP-based rate limiting (Upstash)

**Files:**
- Create: `editor/lib/rate-limit.ts`
- Modify: `editor/app/api/pipeline/route.ts`
- Modify: `editor/package.json` (add `@upstash/ratelimit`, `@upstash/redis`)

**Interfaces:**
- Produces: `checkRateLimit(request: Request) -> Promise<{success: boolean}>` in `editor/lib/rate-limit.ts` — consumed by the upload route.

- [ ] **Step 1: Install dependencies**

Run: `cd editor && npm install @upstash/ratelimit @upstash/redis`

- [ ] **Step 2: Write rate-limit.ts**

```typescript
// editor/lib/rate-limit.ts
import "server-only";

import { Ratelimit } from "@upstash/ratelimit";
import { Redis } from "@upstash/redis";

const redis =
  process.env.UPSTASH_REDIS_REST_URL && process.env.UPSTASH_REDIS_REST_TOKEN
    ? new Redis({
        url: process.env.UPSTASH_REDIS_REST_URL,
        token: process.env.UPSTASH_REDIS_REST_TOKEN,
      })
    : null;

// 3 pipeline starts per IP per hour — conservative starting point per the
// design spec, meant to be tuned against real usage rather than guessed
// precisely up front.
const ratelimit = redis
  ? new Ratelimit({ redis, limiter: Ratelimit.slidingWindow(3, "1 h"), prefix: "caption-tool/pipeline" })
  : null;

export async function checkRateLimit(request: Request): Promise<{ success: boolean }> {
  if (!ratelimit) {
    // Not configured (e.g. local dev without Upstash credentials) — don't
    // block local development on a production-only dependency.
    return { success: true };
  }
  const ip =
    request.headers.get("x-forwarded-for")?.split(",")[0]?.trim() ??
    request.headers.get("x-real-ip") ??
    "unknown";
  const { success } = await ratelimit.limit(ip);
  return { success };
}
```

- [ ] **Step 3: Wire it into the upload route**

In `editor/app/api/pipeline/route.ts`, add the import and the check right after the content-length validation:

```typescript
import { checkRateLimit } from "@/lib/rate-limit";
```

```typescript
  const rateLimit = await checkRateLimit(request);
  if (!rateLimit.success) {
    return Response.json(
      { error: "Too many uploads from this address. Try again later." },
      { status: 429 }
    );
  }
```

- [ ] **Step 4: Type-check**

Run: `cd editor && npx tsc --noEmit`
Expected: no errors.

- [ ] **Step 5: Manual verification**

Without `UPSTASH_REDIS_REST_URL`/`UPSTASH_REDIS_REST_TOKEN` set, confirm uploads still work locally (the no-op path). Once you have an Upstash database (free tier, upstash.com), add the two env vars to `editor/.env.local` and to Vercel's project settings, then confirm a 4th upload within an hour from the same machine gets a 429.

- [ ] **Step 6: Commit**

```bash
git add editor/lib/rate-limit.ts editor/app/api/pipeline/route.ts editor/package.json editor/package-lock.json
git commit -m "$(cat <<'EOF'
Add IP-based rate limiting to the pipeline upload route

The pipeline stays reachable without login (decision #7), so this and
the Fly-box concurrency cap are the actual abuse defense rather than
per-account limits. Upstash holds the per-IP counters since a Vercel
serverless function can't remember request counts between invocations
on its own.

Co-Authored-By: Claude Sonnet 5 <noreply@anthropic.com>
EOF
)"
```

---

## Task 10: Update README and DECISIONS.md

**Files:**
- Modify: `README.md`
- Modify: `DECISIONS.md`

**Interfaces:** none — documentation only.

- [ ] **Step 1: Update DECISIONS.md #8**

Change:
```
8. **OpenAI API keys are the user's responsibility and stay in the browser.**
   The app uses a BYOK (Bring Your Own Key) model. Each user enters their
   own OpenAI key, which is stored only in browser localStorage and sent
   per-request in a header. The key is never written to any database.
   Replicate is used for WhisperX alignment; that cost is absorbed by the
   operator (small at typical usage).
```
to:
```
8. **OpenAI API keys are the user's responsibility and stay in the browser.**
   The app uses a BYOK (Bring Your Own Key) model. Each user enters their
   own OpenAI key, which is stored only in browser localStorage and sent
   per-request in a header. The key is never written to any database.
   WhisperX alignment and CKIP chunking run on a self-hosted always-on
   service (Fly.io); that cost is absorbed by the operator. (Originally
   planned as Replicate — revised during the hosted-pipeline migration
   design after finding the available Replicate model used a different,
   coarser alignment mechanism with no verified Chinese support. See
   docs/superpowers/specs/2026-09-10-hosted-pipeline-migration-design.md.)
```

- [ ] **Step 2: Add a deployment section to README.md**

Add a new `## Deployment` section after the existing `## Setup` section:

```markdown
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
```

- [ ] **Step 3: Commit**

```bash
git add README.md DECISIONS.md
git commit -m "$(cat <<'EOF'
Document the hosted-pipeline deployment and revise decision #8

Co-Authored-By: Claude Sonnet 5 <noreply@anthropic.com>
EOF
)"
```
