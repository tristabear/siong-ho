from unittest.mock import MagicMock

import transcribe


class _FakeAlignModel:
    def to(self, device):
        return self


class _FakeProcessor:
    class tokenizer:
        @staticmethod
        def get_vocab():
            return {}


def _patch_hf_align_loading(monkeypatch, calls: list) -> None:
    """Stand in for the real Hugging Face loaders _load_align_model() calls
    for any model not in torchaudio's pipeline list (i.e. our default) -
    downloading and running the real ~1.2GB checkpoint has no place in a
    unit test."""

    def fake_from_pretrained(model_name, **kwargs):
        calls.append((model_name, kwargs.get("attn_implementation")))
        return _FakeAlignModel()

    monkeypatch.setattr(transcribe.Wav2Vec2ForCTC, "from_pretrained", fake_from_pretrained)
    monkeypatch.setattr(transcribe.Wav2Vec2Processor, "from_pretrained", lambda model_name: _FakeProcessor())


def test_get_align_model_caches_by_model_name(monkeypatch):
    calls = []
    _patch_hf_align_loading(monkeypatch, calls)
    transcribe._align_model_cache.clear()

    first = transcribe.get_align_model(None)
    second = transcribe.get_align_model(None)

    assert first is second
    # loaded once, not twice, and with SDPA attention requested
    assert calls == [(transcribe.DEFAULT_ALIGN_MODEL, "sdpa")]


def test_get_align_model_caches_separately_per_override(monkeypatch):
    calls = []
    _patch_hf_align_loading(monkeypatch, calls)
    transcribe._align_model_cache.clear()

    default = transcribe.get_align_model(None)
    override = transcribe.get_align_model("some/other-checkpoint")

    assert default is not override


def test_get_align_model_requests_sdpa_attention(monkeypatch):
    # SDPA measured ~2.7x less peak memory than the default ("eager")
    # attention for a several-minute clip's forced alignment - the whole
    # point of loading the Hugging Face model ourselves instead of via
    # whisperx.load_align_model(), which has no way to request it.
    calls = []
    _patch_hf_align_loading(monkeypatch, calls)
    transcribe._align_model_cache.clear()

    transcribe.get_align_model(None)

    assert calls[0][1] == "sdpa"


def test_get_align_model_defers_to_whisperx_for_torchaudio_pipelines(monkeypatch):
    # A torchaudio-pipeline model name (e.g. for --align_model on a
    # non-Chinese override) has no Hugging Face `attn_implementation` knob
    # to begin with - stays on whisperx's own loader.
    calls = []

    def fake_load_align_model(language_code, device, model_name):
        calls.append(model_name)
        return (MagicMock(), MagicMock())

    monkeypatch.setattr(transcribe.whisperx, "load_align_model", fake_load_align_model)
    transcribe._align_model_cache.clear()

    torchaudio_model = transcribe.torchaudio.pipelines.__all__[0]
    transcribe.get_align_model(torchaudio_model)

    assert calls == [torchaudio_model]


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


_LONG_TEXT = "。".join(f"這是第{i}句話" for i in range(30)) + "。"
_LONG_DURATION = 200.0


def test_text_cut_points_keeps_short_clips_as_one_range():
    # Regression guard: this is the previous, unconditional behavior for
    # any clip at or under the chunk size - must stay untouched.
    assert transcribe._text_cut_points("哈囉世界", 10.0) == [0, len("哈囉世界")]


def test_text_cut_points_covers_the_full_text_in_order():
    cuts = transcribe._text_cut_points(_LONG_TEXT, _LONG_DURATION)

    assert cuts[0] == 0
    assert cuts[-1] == len(_LONG_TEXT)
    assert cuts == sorted(set(cuts))  # strictly increasing, no dupes


def test_text_cut_points_bounds_long_clips():
    cuts = transcribe._text_cut_points(_LONG_TEXT, _LONG_DURATION)

    assert len(cuts) > 2
    # Sentence-boundary snapping can push a cut a bit past the target -
    # bounded, not exact, is the point (see _pick_cut_index's docstring).
    for c1, c2 in zip(cuts, cuts[1:]):
        seconds = _LONG_DURATION * (c2 - c1) / len(_LONG_TEXT)
        assert seconds <= transcribe.MAX_ALIGN_SEGMENT_SECONDS * 1.5


def test_text_cut_points_prefers_sentence_boundaries():
    cuts = transcribe._text_cut_points(_LONG_TEXT, _LONG_DURATION)

    # Every interior cut should land right after a full stop, not
    # mid-sentence, since sentence breaks are plentiful in this text.
    for cut in cuts[1:-1]:
        assert _LONG_TEXT[cut - 1] == "。"


def test_build_align_chunks_single_chunk_has_no_padding():
    chunks = transcribe._build_align_chunks("哈囉世界", 10.0)

    assert len(chunks) == 1
    chunk = chunks[0]
    assert (chunk["core_start"], chunk["core_end"]) == (0.0, 10.0)
    assert (chunk["ext_start"], chunk["ext_end"]) == (0.0, 10.0)
    assert chunk["ext_text"] == "哈囉世界"


def test_build_align_chunks_cores_cover_duration_contiguously_without_overlap():
    chunks = transcribe._build_align_chunks(_LONG_TEXT, _LONG_DURATION)

    assert len(chunks) > 1
    assert chunks[0]["core_start"] == 0.0
    assert chunks[-1]["core_end"] == _LONG_DURATION
    for a, b in zip(chunks, chunks[1:]):
        assert a["core_end"] == b["core_start"]


def test_build_align_chunks_pads_interior_chunks_on_both_sides():
    chunks = transcribe._build_align_chunks(_LONG_TEXT, _LONG_DURATION)

    first, last = chunks[0], chunks[-1]
    assert first["ext_start"] == first["core_start"] == 0.0
    assert first["ext_end"] > first["core_end"]  # padded on its one interior side
    assert last["ext_end"] == last["core_end"] == _LONG_DURATION
    assert last["ext_start"] < last["core_start"]

    for chunk in chunks[1:-1]:
        assert chunk["ext_start"] < chunk["core_start"]
        assert chunk["ext_end"] > chunk["core_end"]


def test_build_align_chunks_extended_text_includes_the_core_text():
    chunks = transcribe._build_align_chunks(_LONG_TEXT, _LONG_DURATION)

    for chunk in chunks:
        core_text = _LONG_TEXT[
            round(len(_LONG_TEXT) * chunk["core_start"] / _LONG_DURATION):
            round(len(_LONG_TEXT) * chunk["core_end"] / _LONG_DURATION) or len(_LONG_TEXT)
        ]
        assert core_text in chunk["ext_text"]


def test_build_align_chunks_core_offset_and_len_slice_out_exactly_the_core_text():
    # The precise version of the test above: slicing each chunk's
    # ext_text by its own core_offset/core_len must reconstruct the
    # original text exactly, with no gap or overlap between chunks -
    # this is what align_words() actually relies on, not the time fields.
    chunks = transcribe._build_align_chunks(_LONG_TEXT, _LONG_DURATION)

    reconstructed = "".join(
        chunk["ext_text"][chunk["core_offset"]: chunk["core_offset"] + chunk["core_len"]]
        for chunk in chunks
    )
    assert reconstructed == _LONG_TEXT


def test_fix_alignment_anomalies_leaves_a_valid_sequence_unchanged():
    words = [{"word": "a", "start": 0.0, "end": 1.0}, {"word": "b", "start": 1.0, "end": 2.0}]

    assert transcribe._fix_alignment_anomalies([dict(w) for w in words]) == words


def test_fix_alignment_anomalies_clamps_a_backward_jump_at_a_chunk_boundary():
    words = [
        {"word": "a", "start": 0.0, "end": 5.0},
        {"word": "b", "start": 3.0, "end": 3.5},  # next chunk's guess started too early
    ]

    fixed = transcribe._fix_alignment_anomalies(words)

    assert fixed[1]["start"] >= fixed[0]["end"]
    assert fixed[1]["end"] >= fixed[1]["start"]


def test_fix_alignment_anomalies_clamps_an_inverted_word():
    words = [{"word": "a", "start": 2.0, "end": 1.0}]

    fixed = transcribe._fix_alignment_anomalies(words)

    assert fixed[0]["end"] >= fixed[0]["start"]


def test_map_words_to_positions_skips_whitespace():
    ext_text = "AI 你好"
    chunk_words = [
        {"word": "A", "start": 0.0, "end": 0.1},
        {"word": "I", "start": 0.1, "end": 0.2},
        # whisperx drops the space between "AI" and "你好" entirely,
        # rather than emitting an empty word for it.
        {"word": "你", "start": 0.2, "end": 0.3},
        {"word": "好", "start": 0.3, "end": 0.4},
    ]

    paired = transcribe._map_words_to_positions(ext_text, chunk_words)

    assert [position for position, _ in paired] == [0, 1, 3, 4]  # 2 is the space
    assert len(paired) == len(chunk_words)


def test_align_words_handles_a_dropped_whitespace_character(monkeypatch):
    # Reproduces the actual bug found by testing against a real
    # transcript: a space around a Latin/number run ("AI", "1999") gets
    # silently dropped by whisperx, which used to shift every later
    # position in the chunk and scramble that chunk's core slice - not a
    # chunk-boundary problem at all, since it can happen anywhere inside
    # a chunk's own text, which is why chunk-size tuning alone couldn't
    # have fixed it.
    text = "今天要導入 AI 系統。" * 5
    duration = 10.0  # short enough to stay a single, unpadded chunk

    monkeypatch.setattr(transcribe, "get_align_model", lambda name: (MagicMock(), MagicMock()))
    monkeypatch.setattr(transcribe.whisperx, "load_audio", lambda path: MagicMock())

    def fake_align(segments, align_model, align_metadata, audio, device):
        (segment,) = segments
        words, t = [], segment["start"]
        for ch in segment["text"]:
            if ch.isspace():
                continue  # whisperx's actual behavior: dropped, not emitted
            words.append({"word": ch, "start": t, "end": t + 0.1})
            t += 0.1
        return {"word_segments": words}

    monkeypatch.setattr(transcribe.whisperx, "align", fake_align)

    words = transcribe.align_words("audio.mp3", text, duration, None)

    assert "".join(w["word"] for w in words) == text.replace(" ", "")


def test_align_words_reconstructs_the_exact_text_with_no_gap_or_duplicate(monkeypatch):
    # This is the bug the time-based version of this filter actually had:
    # a word placed by the model just outside the *guessed* core window
    # (which the padding exists precisely to allow) was being thrown away
    # by both neighbors, silently dropping characters at every boundary.
    # Position-based slicing must not do that: every chunk always returns
    # one fake word per input character, so a correct reconstruction here
    # depends only on core_offset/core_len lining up, with nothing to do
    # with what timestamps the (fake) model happens to produce.
    text = _LONG_TEXT
    duration = _LONG_DURATION
    chunks = transcribe._build_align_chunks(text, duration)
    assert len(chunks) >= 2

    monkeypatch.setattr(transcribe, "get_align_model", lambda name: (MagicMock(), MagicMock()))
    monkeypatch.setattr(transcribe.whisperx, "load_audio", lambda path: MagicMock())

    def fake_align(segments, align_model, align_metadata, audio, device):
        (segment,) = segments
        chunk_text = segment["text"]
        return {"word_segments": [
            {"word": ch, "start": segment["start"] + i, "end": segment["start"] + i + 1}
            for i, ch in enumerate(chunk_text)
        ]}

    monkeypatch.setattr(transcribe.whisperx, "align", fake_align)

    words = transcribe.align_words("audio.mp3", text, duration, None)

    assert "".join(w["word"] for w in words) == text
