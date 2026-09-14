"""In-memory job registry for the always-on pipeline service. Mirrors the
Job/Stage contract editor/lib/server/jobs.ts exposed when the pipeline ran
as a local subprocess, so the frontend's polling logic needs no changes."""
import asyncio
import resource
import shutil
import time
import traceback
import uuid
from pathlib import Path
from typing import Optional

from chunker import DEFAULT_BREAK_STRATEGY, chunk_transcript, release_drivers
from glossary import apply_glossary, load_glossary
from transcribe import (
    DEFAULT_TRANSCRIPTION_MODEL,
    LANGUAGE,
    align_words,
    build_initial_prompt,
    extract_audio,
    get_duration_seconds,
    release_align_model,
    transcribe_text,
)

MAX_CONCURRENT_JOBS = 3

# align_words (WhisperX) and chunk_transcript (the two CKIP drivers) all run
# against process-wide cached model objects — see get_align_model() in
# transcribe.py and _get_ws_driver()/_get_pos_driver() in chunker.py. Up to
# MAX_CONCURRENT_JOBS jobs can be mid-pipeline at once, each calling into
# these stages from its own asyncio.to_thread() thread, and concurrent
# PyTorch forward passes against one shared model object are not a
# documented-safe pattern. This semaphore serializes only those two stages
# across jobs; extract_audio and transcribe_text don't touch the shared
# models and stay fully concurrent. In effect MAX_CONCURRENT_JOBS becomes a
# queue depth for the ML-heavy stages rather than true parallelism — an
# honest trade-off given the shared model state, and the Fly box only has 2
# shared vCPUs anyway.
_ML_STAGE_LOCK = asyncio.Semaphore(1)


def _log_rss(job_id: str, checkpoint: str) -> None:
    """Print this process's peak RSS so far (ru_maxrss is a running high-water
    mark, in KB on Linux). The pipeline VM has OOM-killed mid-job more than
    once (see release_align_model()'s docstring) without it being clear which
    stage actually tipped it over; this makes that visible in `fly logs` at
    the next crash instead of having to guess from stage timing."""
    rss_mb = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / 1024
    print(f"[job {job_id}] peak RSS after {checkpoint}: {rss_mb:.0f} MB")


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

    # Error/cancelled jobs already have their work dir deleted immediately
    # in _run()'s finally block — they hold no audio and reclaim no disk
    # space by being pruned. They must NOT compete with audio-holding jobs
    # for the same MAX_KEPT_JOBS budget: two unrelated failed uploads
    # finishing after a third user's successful job would otherwise evict
    # that job's still-needed, still-playable audio purely on recency,
    # while that user is actively editing. Their job *records* (small,
    # disk-free) still get a budget so the dict doesn't grow forever, just
    # a much more generous one since keeping one costs nothing but memory.
    MAX_KEPT_FAILED_JOBS = 50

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
        user_glossary: Optional[dict] = None,
    ) -> Job:
        if self._active >= MAX_CONCURRENT_JOBS:
            raise CapacityError()

        job = Job(str(uuid.uuid4()), file_name, work_dir)
        self._jobs[job.id] = job
        self._active += 1
        self._prune_old_jobs(keep_id=job.id)
        job.task = asyncio.create_task(
            self._run(
                job, video_path, openai_api_key, max_chars_per_line, lines_per_element, user_glossary
            )
        )
        return job

    def _prune_old_jobs(self, keep_id: str) -> None:
        finished = [
            j for j in self._jobs.values() if j.id != keep_id and (not j.task or j.task.done())
        ]
        with_audio = sorted(
            (j for j in finished if j.audio_path is not None), key=lambda j: j.updated_at, reverse=True
        )
        without_audio = sorted(
            (j for j in finished if j.audio_path is None), key=lambda j: j.updated_at, reverse=True
        )
        for job in with_audio[self.MAX_KEPT_JOBS :] + without_audio[self.MAX_KEPT_FAILED_JOBS :]:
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
        user_glossary: Optional[dict] = None,
    ) -> None:
        audio_path = job.work_dir / "audio.mp3"
        try:
            glossary = load_glossary()
            if user_glossary:
                # Personal terms layer on top of the shared base and win
                # any conflict — a logged-in user's own corrections, not a
                # replacement for what every anonymous job already gets.
                glossary = {**glossary, **user_glossary}

            _log_rss(job.id, "start")

            job.stage, job.message = "audio", "Extracting audio"
            await asyncio.to_thread(extract_audio, str(video_path), str(audio_path))
            duration = await asyncio.to_thread(get_duration_seconds, str(audio_path))
            job.meta["duration"] = duration
            _log_rss(job.id, f"audio ({duration:.0f}s)")

            job.stage, job.message = "transcribe", "Transcribing speech"
            text = await asyncio.to_thread(
                transcribe_text,
                str(audio_path),
                DEFAULT_TRANSCRIPTION_MODEL,
                build_initial_prompt(glossary),
                openai_api_key,
            )
            _log_rss(job.id, "transcribe")

            job.stage, job.message = "align", "Aligning word timestamps"
            async with _ML_STAGE_LOCK:
                words = await asyncio.to_thread(align_words, str(audio_path), text, duration, None)
                _log_rss(job.id, "align")
                # Freed here, not left cached, so it's never resident at the
                # same time as the chunk stage's CKIP models below - see
                # release_align_model()'s docstring.
                await asyncio.to_thread(release_align_model)
                _log_rss(job.id, "align (model released)")

            job.stage, job.message = "glossary", "Applying glossary corrections"
            transcript = apply_glossary({"language": LANGUAGE, "text": text, "words": words}, glossary)

            job.stage, job.message = "chunk", "Grouping into captions"
            async with _ML_STAGE_LOCK:
                elements = await asyncio.to_thread(
                    chunk_transcript, transcript, max_chars_per_line, lines_per_element, DEFAULT_BREAK_STRATEGY
                )
                _log_rss(job.id, "chunk")
                await asyncio.to_thread(release_drivers)
                _log_rss(job.id, "chunk (models released)")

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
