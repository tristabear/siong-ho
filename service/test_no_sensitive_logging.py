from service.test_main import _client


def test_secrets_never_appear_in_logs(monkeypatch, capsys):
    with _client(monkeypatch) as client:
        client.get(
            "/jobs/does-not-exist",
            headers={
                "x-pipeline-secret": "secret",
                "x-openai-key": "sk-should-never-be-logged",
            },
        )

    captured = capsys.readouterr()
    combined = captured.out + captured.err
    assert "secret" not in combined
    assert "sk-should-never-be-logged" not in combined
