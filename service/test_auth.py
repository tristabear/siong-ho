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
