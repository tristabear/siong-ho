import base64
import hashlib
import hmac
import json
import time

import pytest
from fastapi import HTTPException

from service.auth import require_shared_secret, verify_upload_token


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


def _make_token(secret: str, payload: dict) -> str:
    """Mirrors editor/lib/server/upload-token.ts's signUploadToken() —
    base64url(JSON) + "." + base64url(HMAC-SHA256), both unpadded."""
    body_b64 = base64.urlsafe_b64encode(json.dumps(payload).encode()).decode().rstrip("=")
    sig = (
        base64.urlsafe_b64encode(hmac.new(secret.encode(), body_b64.encode(), hashlib.sha256).digest())
        .decode()
        .rstrip("=")
    )
    return f"{body_b64}.{sig}"


def test_upload_token_accepts_a_valid_token(monkeypatch):
    monkeypatch.setenv("PIPELINE_SHARED_SECRET", "correct-token")
    token = _make_token("correct-token", {"exp": (time.time() + 60) * 1000, "glossary": {"a": "b"}})
    payload = verify_upload_token(x_upload_token=token)
    assert payload["glossary"] == {"a": "b"}


def test_upload_token_rejects_expired_token(monkeypatch):
    monkeypatch.setenv("PIPELINE_SHARED_SECRET", "correct-token")
    token = _make_token("correct-token", {"exp": (time.time() - 60) * 1000})
    with pytest.raises(HTTPException) as exc:
        verify_upload_token(x_upload_token=token)
    assert exc.value.status_code == 401


def test_upload_token_rejects_wrong_signature(monkeypatch):
    monkeypatch.setenv("PIPELINE_SHARED_SECRET", "correct-token")
    token = _make_token("wrong-secret", {"exp": (time.time() + 60) * 1000})
    with pytest.raises(HTTPException) as exc:
        verify_upload_token(x_upload_token=token)
    assert exc.value.status_code == 401


def test_upload_token_rejects_malformed_token(monkeypatch):
    monkeypatch.setenv("PIPELINE_SHARED_SECRET", "correct-token")
    with pytest.raises(HTTPException) as exc:
        verify_upload_token(x_upload_token="not-a-token-at-all")
    assert exc.value.status_code == 401


def test_upload_token_rejects_everything_when_unconfigured(monkeypatch):
    monkeypatch.delenv("PIPELINE_SHARED_SECRET", raising=False)
    token = _make_token("whatever", {"exp": (time.time() + 60) * 1000})
    with pytest.raises(HTTPException) as exc:
        verify_upload_token(x_upload_token=token)
    assert exc.value.status_code == 401
