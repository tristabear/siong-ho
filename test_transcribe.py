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


def _big_glossary(n: int) -> dict:
    # Zero-padded to a fixed width so every generated term is the same length:
    # that way prompt length varies only with the number of terms included,
    # which is the thing under test.
    return {f"錯字{i:05d}": f"正確詞彙{i:05d}" for i in range(n)}


def test_build_initial_prompt_keeps_the_taiwan_preamble_with_an_empty_glossary():
    assert transcribe.build_initial_prompt({}) == transcribe.TAIWAN_BIAS_PREAMBLE


def test_build_initial_prompt_always_keeps_the_full_taiwan_preamble():
    # DECISIONS.md #1 is non-negotiable: however many terms a user has saved,
    # the Taiwan-usage instruction must survive intact and stay at the front.
    prompt = transcribe.build_initial_prompt(_big_glossary(500))

    assert transcribe.TAIWAN_BIAS_PREAMBLE in prompt
    assert prompt.startswith(transcribe.TAIWAN_BIAS_PREAMBLE)


def test_build_initial_prompt_caps_the_injected_term_count():
    prompt = transcribe.build_initial_prompt(_big_glossary(500))

    terms = prompt.split("常見詞彙：", 1)[1].split("、")
    assert len(terms) == transcribe.MAX_PROMPT_TERMS


def test_build_initial_prompt_does_not_grow_with_glossary_size():
    # A merged shared+personal glossary can be arbitrarily large; the prompt
    # must not be, or it crowds the preamble out of the model's window.
    lengths = {
        len(transcribe.build_initial_prompt(_big_glossary(n)))
        for n in (100, 1000, 10000)
    }

    # 100x more glossary entries, byte-for-byte the same prompt.
    assert len(lengths) == 1
    # And the whole thing stays a short prompt, leaving the preamble room.
    assert lengths.pop() < len(transcribe.TAIWAN_BIAS_PREAMBLE) + 600


def test_build_initial_prompt_prioritises_manual_terms(monkeypatch):
    monkeypatch.setattr(transcribe, "MANUAL_PROMPT_TERMS", ["蔣萬安", "李四川"])

    prompt = transcribe.build_initial_prompt(_big_glossary(500))

    assert "蔣萬安" in prompt
    assert "李四川" in prompt


def test_build_initial_prompt_includes_every_term_when_under_the_cap():
    glossary = {"督發局": "都發局", "言究": "研究"}

    prompt = transcribe.build_initial_prompt(glossary)

    assert "都發局" in prompt
    assert "研究" in prompt


def test_split_into_align_segments_keeps_short_clips_as_one_segment():
    # Regression guard: this is the previous, unconditional behavior for
    # any clip at or under the chunk size - must stay untouched.
    segments = transcribe._split_into_align_segments("哈囉世界", 10.0)

    assert segments == [{"start": 0.0, "end": 10.0, "text": "哈囉世界"}]


def test_split_into_align_segments_bounds_long_clips():
    text = "。".join(f"這是第{i}句話" for i in range(30)) + "。"
    duration = 200.0

    segments = transcribe._split_into_align_segments(text, duration)

    assert len(segments) > 1
    # Sentence-boundary snapping can push a cut a bit past the target -
    # bounded, not exact, is the point (see _pick_cut_index's docstring).
    for seg in segments:
        assert seg["end"] - seg["start"] <= transcribe.MAX_ALIGN_SEGMENT_SECONDS * 1.5


def test_split_into_align_segments_covers_the_full_text_and_duration_contiguously():
    text = "。".join(f"這是第{i}句話" for i in range(30)) + "。"
    duration = 200.0

    segments = transcribe._split_into_align_segments(text, duration)

    assert "".join(s["text"] for s in segments) == text
    assert segments[0]["start"] == 0.0
    assert segments[-1]["end"] == duration
    for a, b in zip(segments, segments[1:]):
        assert a["end"] == b["start"]


def test_split_into_align_segments_prefers_sentence_boundaries():
    text = "。".join(f"這是第{i}句話" for i in range(30)) + "。"
    duration = 200.0

    segments = transcribe._split_into_align_segments(text, duration)

    # Every cut but the very last should land right after a full stop,
    # not mid-sentence, since sentence breaks are plentiful in this text.
    for seg in segments[:-1]:
        assert seg["text"].endswith("。")
