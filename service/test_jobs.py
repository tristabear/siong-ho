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
