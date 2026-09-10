import tempfile
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

import service.jobs as jobs_module
import service.main as main_module
from service.jobs import Job, job_store


def _client(monkeypatch) -> TestClient:
    monkeypatch.setenv("PIPELINE_SHARED_SECRET", "secret")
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


def _spy_on_mkdtemp(monkeypatch, created: dict) -> None:
    # POST /jobs creates its work dir via tempfile.mkdtemp() before it ever
    # calls job_store.start(). Wrapping mkdtemp (rather than replacing it)
    # keeps the real temp-dir creation intact while letting the test learn
    # which directory to check for cleanup afterward.
    original_mkdtemp = tempfile.mkdtemp

    def spy_mkdtemp(*args, **kwargs):
        path = original_mkdtemp(*args, **kwargs)
        created["work_dir"] = path
        return path

    monkeypatch.setattr(main_module.tempfile, "mkdtemp", spy_mkdtemp)


def test_post_jobs_over_capacity_returns_429_and_cleans_up_work_dir(monkeypatch):
    # Zero capacity means job_store.start() raises CapacityError on the
    # very first call, before any background pipeline task is created.
    monkeypatch.setattr(jobs_module, "MAX_CONCURRENT_JOBS", 0)

    created: dict = {}
    _spy_on_mkdtemp(monkeypatch, created)

    with _client(monkeypatch) as client:
        response = client.post(
            "/jobs",
            params={"filename": "clip.mp4"},
            headers={"x-pipeline-secret": "secret", "x-openai-key": "sk-test"},
            content=b"fake video bytes",
        )

    assert response.status_code == 429
    assert "work_dir" in created
    assert not Path(created["work_dir"]).exists()


def test_post_jobs_over_size_limit_returns_413_and_cleans_up_work_dir(monkeypatch):
    monkeypatch.setattr(main_module, "MAX_UPLOAD_BYTES", 10)

    created: dict = {}
    _spy_on_mkdtemp(monkeypatch, created)

    # A generator body forces httpx to stream via chunked transfer encoding
    # with no Content-Length header, so this exercises the *streaming-time*
    # size check (the one whose cleanup the bundled minor fix addresses)
    # rather than the earlier Content-Length precheck, which would 413
    # before a work dir is ever created.
    def oversized_body():
        yield b"this payload is well over ten bytes"

    with _client(monkeypatch) as client:
        response = client.post(
            "/jobs",
            params={"filename": "clip.mp4"},
            headers={"x-pipeline-secret": "secret", "x-openai-key": "sk-test"},
            content=oversized_body(),
        )

    assert response.status_code == 413
    assert "work_dir" in created
    assert not Path(created["work_dir"]).exists()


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
