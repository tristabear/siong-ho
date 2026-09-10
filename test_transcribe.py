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
