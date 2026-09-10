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
