import asyncio
from uuid import uuid4

import httpx

from app import chat, food, harness, session, web_history
from app.main import app


def test_history_requires_sign_in_and_uses_authenticated_client(monkeypatch):
    calls = []
    ctx = (uuid4(), object())
    thread, req = uuid4(), uuid4()

    async def lookup(account, name):
        assert account == ctx and name == "get_inventory"
        return {"stock": []}

    async def rpc(client, name, body=None):
        assert client is ctx[1]
        calls.append(name)
        if name == "remove_web_thread":
            assert body == {"p_thread": str(thread)}
            return True
        if name == "web_threads":
            return [dict(thread=str(thread), title="첫 대화")]
        if name == "web_turns":
            assert body == {"p_thread": str(thread), "p_before": str(req)}
            return [
                dict(
                    thread=str(thread),
                    request_id=str(uuid4()),
                    title="첫 대화",
                    question=q,
                    card=harness.card(
                        "chat", "어떤 걸 할까요?\n1) 환기\n2) 세탁\n번호로 골라 주세요."
                    ).model_dump(),
                    selected=None,
                )
                for q in ("나중", "처음")
            ]
        assert name == "save_web_turn" and body["p_thread"] == str(thread)
        assert body["p_request"] == str(req)
        if body["p_selected"] is not None:
            assert body["p_question"] is None and body["p_card"] is None
            return body["p_selected"] == "메뉴"
        assert body["p_question"] == "재고" and body["p_card"]["type"] == "inventory"
        return True

    monkeypatch.setattr(food, "rpc", rpc)
    monkeypatch.setattr(chat.bridge, "call", lookup)

    async def run():
        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="http://test"
        ) as c:
            assert (await c.get("/web/history")).status_code == 401
            path = "/web/history/remove"
            payload = {"thread": str(thread)}
            assert (await c.post(path, json=payload)).status_code == 401
            monkeypatch.setitem(app.dependency_overrides, session.current, lambda: ctx)
            assert (
                await c.post("/chat", json={"request_id": str(req), "message": "재고"})
            ).status_code == 200
            assert calls == []
            res = await c.post(
                "/chat",
                json={"request_id": str(req), "message": "재고"},
                headers={"X-Conversation-Id": str(thread)},
            )
            assert res.status_code == 200 and "event: completed" in res.text
            assert calls == ["save_web_turn"]
            rooms = await c.get("/web/history/threads")
            assert rooms.json() == [dict(thread=str(thread), title="첫 대화")]
            rows = await c.get(f"/web/history?thread={thread}&before={req}")
            assert rows.headers["cache-control"] == "no-store"
            assert [r["question"] for r in rows.json()["turns"]] == ["처음", "나중"]
            restored = rows.json()["turns"][0]["card"]
            assert restored["message"] == "어떤 걸 할까요?"
            assert restored["data"]["options"] == [{"label": "환기"}, {"label": "세탁"}]
            choice = dict(thread=str(thread), request_id=str(req), selected="메뉴")
            assert (await c.post("/web/history/choice", json=choice)).status_code == 200
            assert (
                await c.post(
                    "/web/history/choice", json=choice | {"selected": "없는 메뉴"}
                )
            ).status_code == 409
            assert (
                await c.post(
                    "/web/history/choice", json=choice | {"user_id": str(uuid4())}
                )
            ).status_code == 422

            forged = payload | {"user_id": str(uuid4())}
            assert (await c.post(path, json=forged)).status_code == 422
            assert (await c.post(path, json=payload)).json() is True
            assert calls.count("remove_web_thread") == 1

    asyncio.run(run())


def test_archive_failure_preserves_reply(monkeypatch):
    async def fail(client, name, body):
        assert body["p_question"] == "집에서 요리"
        raise httpx.ConnectError("offline")

    monkeypatch.setattr(food, "rpc", fail)
    result = harness.card("chat", "답변").model_dump()
    body = harness.Input(action="cook", request_id=uuid4())
    assert asyncio.run(web_history.archive(None, uuid4(), body, result)) == result | {
        "history_saved": False
    }
    assert "history_saved" not in result
