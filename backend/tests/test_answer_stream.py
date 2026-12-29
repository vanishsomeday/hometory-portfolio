import asyncio
import json
from uuid import uuid4

import httpx
import pytest

from app import answer_stream, chat, dialogue, harness


def data(content="", finish=None):
    return (
        "data: "
        + json.dumps(
            {"choices": [{"delta": {"content": content}, "finish_reason": finish}]}
        )
        + "\n\n"
    )


def test_numbered_replies_do_not_flash_during_stream():
    prompt = "어떤 방식으로 할까요?"
    answer = prompt + "\n1) 분류\n2) 정리\n번호를 골라 주세요."
    for end in range(len(answer) + 1):
        raw = json.dumps(dict(tool="none", answer=answer[:end]))
        assert answer_stream.visible_prefix(raw).rstrip("\n") == prompt[:end]


def test_progress_before_final_and_usage(monkeypatch):
    async def run():
        q = asyncio.Queue()
        usage = {}
        body = harness.Input(message="인사해 줘", request_id=uuid4())
        obj = dict(
            request="internal",
            facts=[],
            dish=None,
            cooking_quote="",
            method_change_quote="",
            inventory_items=[],
            changes=[],
            ledger=None,
            tool="none",
            related_turns=[],
            exclude_previous=False,
            use_recipe_sources=False,
            total_minutes=None,
            interval_minutes=None,
            topics=[],
            explain=False,
            answer='안녕 "토리"\n반가워요',
            choices=None,
        )
        raw = json.dumps(obj, ensure_ascii=False)
        pos = raw.index("안녕") + 2

        class Packets(httpx.AsyncByteStream):
            async def __aiter__(self):
                yield data(raw[:pos]).encode()
                assert "event: plan" in q.get_nowait()
                first = q.get_nowait()
                assert (
                    "event: text_delta" in first
                    and "안녕" in first
                    and "internal" not in first
                )
                yield data(raw[pos:], "stop").encode()
                yield b'data: {"choices":[],"usage":{"completion_tokens":9}}\n\ndata: [DONE]\n\n'

        def handle(req):
            assert json.loads(req.content)["stream"] is True
            return httpx.Response(
                200, headers={"content-type": "text/event-stream"}, stream=Packets()
            )

        client = httpx.AsyncClient(transport=httpx.MockTransport(handle))
        monkeypatch.setattr(httpx, "AsyncClient", lambda **kwargs: client)
        monkeypatch.setenv("OPENAI_API_KEY", "mock")
        result = await chat.respond(body, None, q, usage)
        assert result.message == obj["answer"]
        assert usage["completion_tokens"] == 9
        assert (
            json.loads(q.get_nowait().split("data: ")[1])["text"] == obj["answer"][2:]
        )
        assert q.empty() and answer_stream.sink.get() is None

    asyncio.run(run())


def test_out_of_scope_never_streams_or_saves_model_content(monkeypatch):
    async def run():
        q = asyncio.Queue()
        body = harness.Input(message="영화 추천해줘", request_id=uuid4())
        raw = json.dumps(
            dict(
                request=body.message,
                tool="out_of_scope",
                dish=None,
                cooking_quote="",
                method_change_quote="",
                inventory_items=[],
                changes=[],
                ledger=None,
                facts=[dict(name="오븐", state="없음", quote="오븐 없어")],
                answer="hidden answer",
                related_turns=[],
                exclude_previous=False,
                use_recipe_sources=False,
                total_minutes=None,
                interval_minutes=None,
                topics=[],
                explain=False,
                choices=None,
            )
        )
        pos = raw.index("answer", raw.index("hidden"))

        def handle(req):
            return httpx.Response(
                200,
                headers={"content-type": "text/event-stream"},
                text=data(raw[:pos]) + data(raw[pos:], "stop") + "data: [DONE]\n\n",
            )

        def check_facts(message, facts):
            assert not facts
            return {}

        client = httpx.AsyncClient(transport=httpx.MockTransport(handle))
        monkeypatch.setattr(httpx, "AsyncClient", lambda **kwargs: client)
        monkeypatch.setattr(chat.memory, "changes", check_facts)
        monkeypatch.setenv("OPENAI_API_KEY", "mock")
        result = await chat.respond(body, None, q, {})
        assert result.message == dialogue.SCOPE_NOTICE
        assert "event: plan" in q.get_nowait()
        assert q.empty() and answer_stream.sink.get() is None

    asyncio.run(run())


def test_truncated_or_private():
    assert not answer_stream.visible_prefix(
        '{"tool":"search_guides","answer":"unchecked'
    )
    assert not answer_stream.visible_prefix('{"request":"hidden')
    response = httpx.Response(
        200, text=data('{"tool":"none","answer":"hi"}') + "data: [DONE]\n\n"
    )
    with pytest.raises(ValueError, match="incomplete"):
        asyncio.run(
            answer_stream.read_decision(response, dialogue.Decision, lambda _: None)
        )


@pytest.mark.parametrize("stream", [True, False])
def test_output_limit_is_not_retried_or_accepted(stream, monkeypatch):
    calls = []

    def handle(req):
        calls.append(json.loads(req.content)["max_completion_tokens"])
        if stream:
            return httpx.Response(
                200,
                headers={"content-type": "text/event-stream"},
                text=data('{"tool":"none","answer":"unfinished', "length")
                + "data: [DONE]\n\n",
            )
        return httpx.Response(200, json={"choices": [{"finish_reason": "length"}]})

    client = httpx.AsyncClient(transport=httpx.MockTransport(handle))
    monkeypatch.setattr(httpx, "AsyncClient", lambda **kwargs: client)
    monkeypatch.setenv("OPENAI_API_KEY", "mock")
    monkeypatch.setenv("OPENAI_MODEL", "gpt-5.4-nano")
    body = harness.Input(message="조금 짰는데 어떻게 바꿀까요?", request_id=uuid4())
    with pytest.raises(harness.ProviderError, match="output_limit"):
        asyncio.run(chat.respond(body, None, asyncio.Queue(), {}))
    assert calls == [700]


def test_stream_rejection_only_retries_before_output(caplog):
    async def run(status, param):
        calls = []

        def handle(req):
            calls.append(json.loads(req.content))
            if len(calls) == 1:
                return httpx.Response(
                    status,
                    json={"error": {"param": param, "message": "sensitive-example"}},
                )
            return httpx.Response(200, json={"choices": []})

        original = {
            "stream": True,
            "stream_options": {"include_usage": True},
            "model": "gpt-5-mini",
        }
        async with httpx.AsyncClient(transport=httpx.MockTransport(handle)) as client:
            try:
                async with harness.completion(client, "fake-key", original) as r:
                    assert r.status_code == 200
            except harness.ProviderError:
                assert status == 429 or param != "stream"
        assert original["stream"]
        return calls

    for code in [400, 403]:
        calls = asyncio.run(run(code, "stream"))
        assert len(calls) == 2 and calls[1] == {"model": "gpt-5-mini"}
    assert len(asyncio.run(run(429, "stream"))) == 1
    assert len(asyncio.run(run(400, "response_format"))) == 1
    assert "sensitive-example" not in caplog.text and "fake-key" not in caplog.text
