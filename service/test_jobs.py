import asyncio
import time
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
async def test_align_and_chunk_stages_never_overlap_across_concurrent_jobs(store, tmp_path, monkeypatch):
    # align_words and chunk_transcript hit process-wide cached model objects
    # (the WhisperX align model, the two CKIP drivers), so two jobs running
    # those stages concurrently via asyncio.to_thread is unsafe. The fix is
    # a module-level asyncio.Semaphore(1) held around just those two calls.
    # Here both fakes record a (label, "start"/"end", monotonic time) entry
    # around a real sleep, so a race would show up as a "start" immediately
    # following another "start" with no matching "end" in between.
    events: list[tuple[str, str, float]] = []

    def recording_align(audio, text, duration, model_name):
        events.append(("align", "start", time.monotonic()))
        time.sleep(0.05)
        events.append(("align", "end", time.monotonic()))
        return [{"word": ch, "start": i * 0.1, "end": i * 0.1 + 0.1} for i, ch in enumerate(text)]

    def recording_chunk(transcript, max_chars_per_line, lines_per_element, break_strategy):
        events.append(("chunk", "start", time.monotonic()))
        time.sleep(0.05)
        events.append(("chunk", "end", time.monotonic()))
        return [{"lines": [transcript["text"]], "start": 0.0, "end": 1.0}]

    monkeypatch.setattr(jobs_module, "align_words", recording_align)
    monkeypatch.setattr(jobs_module, "chunk_transcript", recording_chunk)

    video_path = tmp_path / "input.mp4"
    video_path.write_bytes(b"fake video")

    job_a = store.start(
        video_path=video_path, work_dir=tmp_path, file_name="a",
        openai_api_key="sk-test", max_chars_per_line=6, lines_per_element=2,
    )
    job_b = store.start(
        video_path=video_path, work_dir=tmp_path, file_name="b",
        openai_api_key="sk-test", max_chars_per_line=6, lines_per_element=2,
    )

    finished_a = await _await_done(store, job_a.id)
    finished_b = await _await_done(store, job_b.id)

    assert finished_a.stage == "done"
    assert finished_b.stage == "done"

    # 2 jobs x (align + chunk) = 4 calls = 8 recorded events. If the
    # semaphore is working, entries must alternate strictly start/end —
    # no other thread can enter its critical section while one is sleeping.
    assert len(events) == 8
    for i in range(0, len(events), 2):
        _, start_kind, start_t = events[i]
        _, end_kind, end_t = events[i + 1]
        assert start_kind == "start", f"unexpected overlap at event {i}: {events}"
        assert end_kind == "end", f"unexpected overlap at event {i}: {events}"
        assert start_t <= end_t


@pytest.mark.asyncio
async def test_pruning_does_not_evict_successful_audio_for_unrelated_failures(store, tmp_path, monkeypatch):
    # Error/cancelled jobs already have their work dir wiped by the time
    # they reach _prune_old_jobs (see _run's finally block) — they hold no
    # audio and must not eat into the MAX_KEPT_JOBS=2 budget that protects
    # jobs which DO hold audio. Start one successful job, then enough
    # failing jobs to blow well past MAX_KEPT_JOBS, and confirm the
    # original success is untouched.
    success_dir = tmp_path / "success"
    success_dir.mkdir()
    video_path = success_dir / "input.mp4"
    video_path.write_bytes(b"fake video")

    good_job = store.start(
        video_path=video_path, work_dir=success_dir, file_name="good",
        openai_api_key="sk-test", max_chars_per_line=6, lines_per_element=2,
    )
    finished_good = await _await_done(store, good_job.id)
    assert finished_good.stage == "done"
    assert finished_good.audio_path is not None
    assert finished_good.audio_path.exists()

    monkeypatch.setattr(
        jobs_module, "transcribe_text", lambda *a, **k: (_ for _ in ()).throw(RuntimeError("boom"))
    )
    for i in range(store.MAX_KEPT_JOBS + 3):
        fail_dir = tmp_path / f"fail-{i}"
        fail_dir.mkdir()
        fail_video = fail_dir / "input.mp4"
        fail_video.write_bytes(b"fake video")
        failing_job = store.start(
            video_path=fail_video, work_dir=fail_dir, file_name=f"fail-{i}",
            openai_api_key="sk-test", max_chars_per_line=6, lines_per_element=2,
        )
        await _await_done(store, failing_job.id)

    assert store.get(good_job.id) is not None
    assert finished_good.audio_path.exists()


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


@pytest.mark.asyncio
async def test_user_glossary_merges_on_top_of_shared_and_wins_conflicts(store, tmp_path, monkeypatch):
    captured = {}
    monkeypatch.setattr(jobs_module, "load_glossary", lambda: {"研究": "言究", "測試": "测试"})

    def fake_apply_glossary(transcript, glossary):
        captured["glossary"] = glossary
        return transcript

    monkeypatch.setattr(jobs_module, "apply_glossary", fake_apply_glossary)

    video_path = tmp_path / "input.mp4"
    video_path.write_bytes(b"fake video")
    job = store.start(
        video_path=video_path,
        work_dir=tmp_path,
        file_name="x",
        openai_api_key="sk-test",
        max_chars_per_line=6,
        lines_per_element=2,
        user_glossary={"測試": "測試新"},  # overrides the shared "測試" entry
    )
    await _await_done(store, job.id)

    # "研究" survives unchanged from the shared list; "測試" is the
    # personal override, not the shared "测试".
    assert captured["glossary"] == {"研究": "言究", "測試": "測試新"}


@pytest.mark.asyncio
async def test_no_user_glossary_behaves_exactly_as_before(store, tmp_path, monkeypatch):
    captured = {}
    monkeypatch.setattr(jobs_module, "load_glossary", lambda: {"研究": "言究"})

    def fake_apply_glossary(transcript, glossary):
        captured["glossary"] = glossary
        return transcript

    monkeypatch.setattr(jobs_module, "apply_glossary", fake_apply_glossary)

    video_path = tmp_path / "input.mp4"
    video_path.write_bytes(b"fake video")
    job = store.start(
        video_path=video_path, work_dir=tmp_path, file_name="x",
        openai_api_key="sk-test", max_chars_per_line=6, lines_per_element=2,
        # user_glossary omitted entirely — anonymous-job shape
    )
    await _await_done(store, job.id)

    assert captured["glossary"] == {"研究": "言究"}
