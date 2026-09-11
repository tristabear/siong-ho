import json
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


def test_post_jobs_client_disconnect_cleans_up_work_dir(monkeypatch):
    # A phone losing signal mid-upload makes Starlette's Request.stream()
    # raise ClientDisconnect from *inside* the streaming-to-disk loop, after
    # work_dir already exists on disk but before job_store.start() is ever
    # reached. Simulated by patching Request.stream itself, since driving a
    # real disconnect through TestClient's in-process transport isn't
    # practical — the exception this raises is exactly what Starlette raises
    # for a real "http.disconnect" ASGI event.
    from starlette.requests import ClientDisconnect, Request

    created: dict = {}
    _spy_on_mkdtemp(monkeypatch, created)

    async def flaky_stream(self):
        yield b"partial bytes, then the client vanishes"
        raise ClientDisconnect()

    monkeypatch.setattr(Request, "stream", flaky_stream)

    with _client(monkeypatch) as client:
        with pytest.raises(ClientDisconnect):
            client.post(
                "/jobs",
                params={"filename": "clip.mp4"},
                headers={"x-pipeline-secret": "secret", "x-openai-key": "sk-test"},
                content=b"fake video bytes",
            )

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
        open_ended = client.get(
            "/jobs/test-job/audio",
            headers={"x-pipeline-secret": "secret", "range": "bytes=8-"},
        )

    assert full.status_code == 200
    assert full.content == audio_bytes
    assert ranged.status_code == 206
    assert ranged.content == audio_bytes[2:6]
    assert ranged.headers["content-range"] == "bytes 2-5/10"
    assert open_ended.status_code == 206
    assert open_ended.content == audio_bytes[8:]
    assert open_ended.headers["content-range"] == "bytes 8-9/10"


def test_audio_endpoint_rejects_suffix_range_as_416(monkeypatch, tmp_path):
    # "bytes=-500" is a suffix range (the last 500 bytes) — a format this
    # endpoint does not implement. The old unanchored regex
    # `re.match(r"bytes=(\d*)-(\d*)", ...)` matched this with an EMPTY start
    # group, defaulted start to 0, and silently served the entire file under
    # a 206 claiming to be a range — the client had no way to detect the
    # mismatch. It must now be rejected as 416 rather than misread.
    audio_bytes = b"0123456789"
    audio_path = tmp_path / "audio.mp3"
    audio_path.write_bytes(audio_bytes)

    job = Job("suffix-range-job", "clip", tmp_path)
    job.audio_path = audio_path
    job_store._jobs["suffix-range-job"] = job

    with _client(monkeypatch) as client:
        response = client.get(
            "/jobs/suffix-range-job/audio",
            headers={"x-pipeline-secret": "secret", "range": "bytes=-500"},
        )

    assert response.status_code == 416
    assert response.headers["content-range"] == f"bytes */{len(audio_bytes)}"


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


def test_start_job_forwards_user_glossary_header(monkeypatch, tmp_path):
    captured = {}
    original_start = job_store.start

    def spy_start(*args, **kwargs):
        captured["user_glossary"] = kwargs.get("user_glossary")
        return original_start(*args, **kwargs)

    monkeypatch.setattr(job_store, "start", spy_start)

    with _client(monkeypatch) as client:
        response = client.post(
            "/jobs",
            content=b"fake video bytes",
            headers={
                "x-pipeline-secret": "secret",
                "x-openai-key": "sk-test",
                "x-user-glossary": json.dumps({"研究": "言究"}),
            },
        )

    assert response.status_code == 202
    assert captured["user_glossary"] == {"研究": "言究"}


def test_start_job_rejects_malformed_user_glossary_header(monkeypatch):
    with _client(monkeypatch) as client:
        response = client.post(
            "/jobs",
            content=b"fake video bytes",
            headers={
                "x-pipeline-secret": "secret",
                "x-openai-key": "sk-test",
                "x-user-glossary": "not valid json",
            },
        )

    assert response.status_code == 400


def test_start_job_rejects_valid_json_that_is_not_an_object(monkeypatch):
    # "[1,2,3]" is syntactically valid JSON — json.loads succeeds and
    # returns a list, not a dict. Without an explicit type check this value
    # would sail past main.py's parsing, get handed to
    # job_store.start(user_glossary=[1, 2, 3]), and only blow up later
    # inside the background job task's {**glossary, **user_glossary} spread
    # — well after the client already got a 202. That must be rejected
    # here, at request time, as a clean 400 instead.
    with _client(monkeypatch) as client:
        response = client.post(
            "/jobs",
            content=b"fake video bytes",
            headers={
                "x-pipeline-secret": "secret",
                "x-openai-key": "sk-test",
                "x-user-glossary": json.dumps([1, 2, 3]),
            },
        )

    assert response.status_code == 400


@pytest.mark.parametrize(
    "payload",
    [
        {"a": 123},        # non-string value
        {"a": None},       # null value
        {"a": ["b"]},      # nested container as a value
        {"a": {"b": "c"}},
    ],
    ids=["int-value", "null-value", "list-value", "dict-value"],
)
def test_start_job_rejects_non_string_glossary_values(monkeypatch, payload):
    # Same bug class as the list case above, one level deeper: the container
    # IS a dict, so an isinstance(..., dict) check passes, but apply_glossary()
    # does string work on every key and value. Without a contents check this
    # gets a 202 and then raises TypeError inside the background task, where
    # the client can never see it.
    with _client(monkeypatch) as client:
        response = client.post(
            "/jobs",
            content=b"fake video bytes",
            headers={
                "x-pipeline-secret": "secret",
                "x-openai-key": "sk-test",
                "x-user-glossary": json.dumps(payload),
            },
        )

    assert response.status_code == 400


def test_start_job_accepts_the_ascii_escaped_header_the_editor_actually_sends(
    monkeypatch, tmp_path
):
    # Regression guard for the cross-language boundary that no test covered:
    # the editor cannot send raw UTF-8 here, because `fetch` rejects header
    # values above U+00FF outright. asciiSafeJSON() in editor/lib/ascii-json.ts
    # escapes them, and the literal below is that function's real output for
    # {"督發局": "都發局"}. Every other test in this file builds its header with
    # json.dumps, which happens to produce the same ASCII-escaped shape — so
    # this asserts on the producer's actual bytes rather than a stand-in.
    captured = {}
    original_start = job_store.start

    def spy_start(*args, **kwargs):
        captured["user_glossary"] = kwargs.get("user_glossary")
        return original_start(*args, **kwargs)

    monkeypatch.setattr(job_store, "start", spy_start)

    from_javascript = '{"\\u7763\\u767c\\u5c40":"\\u90fd\\u767c\\u5c40"}'
    assert from_javascript.isascii()  # or `fetch` could not have sent it

    with _client(monkeypatch) as client:
        response = client.post(
            "/jobs",
            content=b"fake video bytes",
            headers={
                "x-pipeline-secret": "secret",
                "x-openai-key": "sk-test",
                "x-user-glossary": from_javascript,
            },
        )

    assert response.status_code == 202
    # Decoded back to real Chinese characters, not left as escape sequences.
    assert captured["user_glossary"] == {"督發局": "都發局"}
