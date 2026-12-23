import asyncio
import json
from types import SimpleNamespace
from uuid import uuid4

import httpx
import pytest
from fastapi import HTTPException

from app import guides, harness, session
from app.bridge import Bridge, bridge
from app.main import app

SOURCE = {
    "publisher": "한국소비자원",
    "title": "결로",
    "excerpt": "근거 문단",
    "url": "https://www.kca.go.kr/webzine/",
    "chunk_id": str(uuid4()),
}


def test_plan():
    assert guides.plan("계란밥 요리 추천") is None
    assert guides.plan("재고") is None
    assert guides.plan("달걀 며칠 보관 가능해?") == ((), ())
    assert guides.plan("창가에 이슬이 맺혀")[1][0] == 1
    assert guides.plan("날고기 보관법")[1][5] == 1
    assert guides.plan("계란 보관법")[1][4] == 1


def test_guides_cache_and_chat(monkeypatch):
    calls = []
    rows = []
    guides.cache.clear()

    async def lookup(ctx, name, **args):
        assert name == "search_guides"
        calls.append(args)
        return {"sources": [SOURCE]}

    async def model(message, *, guide):
        assert guide and json.loads(message)["evidence"] == ["근거 문단"]
        yield "kind", "chat"
        yield "text_delta", "답변"

    uid = str(uuid4())

    def api(req):
        if req.url.path.endswith("/user"):
            return httpx.Response(
                200, json={"id": uid, "app_metadata": {"team5": True}}
            )
        if req.url.path.endswith("ai_usage_logs"):
            return httpx.Response(201)
        if req.method == "POST":
            rows.append(dict(json.loads(req.content), id=str(uuid4())))
        if req.method == "PATCH":
            rows[0].update(json.loads(req.content))
        return httpx.Response(200, json=rows)

    def db(token=None):
        return httpx.AsyncClient(
            transport=httpx.MockTransport(api),
            base_url="https://test.invalid",
            headers={"Authorization": "Bearer fake"},
        )

    monkeypatch.setattr(bridge, "call", lookup)
    monkeypatch.setattr(session, "database", db)
    monkeypatch.setattr(harness, "generate", model)
    monkeypatch.setenv("OPENAI_API_KEY", "mock")

    async def run():
        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app),
            base_url="http://test",
            headers={"Authorization": "Bearer fake"},
        ) as c:

            async def ask(msg):
                r = await c.post(
                    "/chat", json={"message": msg, "request_id": str(uuid4())}
                )
                return json.loads(
                    r.text.split("event: component\ndata: ")[1].splitlines()[0]
                )

            assert (await ask("결로 예방법"))["sources"] == [SOURCE]
            assert not rows
            assert (await ask("결로 예방법"))["message"] == SOURCE["excerpt"]
            assert (await ask("결로 어떻게 예방해?"))["message"] == "답변"
            assert len(calls) == 1 and "예방법" not in json.dumps(
                calls, ensure_ascii=False
            )
            assert rows[0]["result"]["sources"] == [SOURCE]
            assert (await ask("우유 보관 며칠?"))["state"] == "needs_input"

    try:
        asyncio.run(run())
    finally:
        guides.cache.clear()


def test_stdio_isolation(monkeypatch):
    # Exercise the actual child over stdio against an ephemeral local RPC fixture.
    async def run():
        async def rpc(reader, writer):
            header = (await reader.readuntil(b"\r\n\r\n")).decode().lower()
            amount = 1 if "bearer first" in header else 2
            data = {
                "stock": [{"name": "두부", "quantity": amount, "unit": "모"}],
                "ledger": ["private"],
                "spent": amount,
                "preferences": {},
            }
            if "search_guides" in header:
                data = {"sources": [SOURCE]}
            payload = json.dumps(data).encode()
            writer.write(
                b"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: "
                + str(len(payload)).encode()
                + b"\r\n\r\n"
                + payload
            )
            await writer.drain()
            writer.close()

        server = await asyncio.start_server(rpc, "127.0.0.1", 0)
        port = server.sockets[0].getsockname()[1]
        monkeypatch.setenv("SUPABASE_URL", f"http://127.0.0.1:{port}")
        monkeypatch.setenv("SUPABASE_PUBLISHABLE_KEY", "mock")
        from app.bridge import ToolRouter

        b = ToolRouter()

        def ctx(name):
            return (None, SimpleNamespace(headers={"Authorization": "Bearer " + name}))

        async with server:
            b.start(b.household)
            await asyncio.wait_for(b.household.ready.wait(), 20)
            try:
                with pytest.raises(HTTPException) as error:
                    await b.call(ctx("first"), "confirm_food")
                assert error.value.status_code == 403
                a, c = await asyncio.gather(
                    b.call(ctx("first"), "get_inventory"),
                    b.call(ctx("second"), "get_inventory"),
                )
                assert (
                    "ledger" not in a
                    and a["stock"][0]["quantity"] == 1
                    and c["stock"][0]["quantity"] == 2
                )
                from app.external import KEYS

                for key in KEYS:
                    monkeypatch.delenv(key, raising=False)
                external = await b.call(
                    ctx("first"),
                    "get_walk_routes",
                    params={"origin": "서울역", "minutes": 30},
                )
                assert external["status"] == "unconfigured"
                original = b.household.session
                b.external.reset.set()
                await asyncio.sleep(0.05)
                assert (await b.call(ctx("first"), "get_budget"))["stock"] == []
                assert b.household.session is original and b.household.ready.is_set()
                assert (
                    await b.call(
                        ctx("first"), "search_guides", terms=["결로"], features=[1] * 8
                    )
                )["sources"] == [SOURCE]
            finally:
                await b.close()

    asyncio.run(run())


def test_stop_during_mcp_start():

    async def run():
        for _ in range(3):
            instance = Bridge()
            worker = asyncio.create_task(instance.run())
            await asyncio.sleep(0.05)
            instance.stop()
            await asyncio.wait_for(worker, timeout=20)
            assert not instance.ready.is_set() and instance.session is None

    asyncio.run(run())


def test_related_vocabulary():
    assert guides.plan("계란은 어디 넣어?")[1][4] == 1
    assert guides.plan("날고기랑 칼 같이 써?")[1][6] == 1
    assert guides.plan("공기 순환 어떻게 해?")[1][1] == 1
    assert guides.plan("건조기 추천해줘") is None


def test_transport_isolation(monkeypatch):
    from app.bridge import ToolRouter

    router = ToolRouter()

    async def run():
        async def fake(ctx, name, **args):
            return name

        monkeypatch.setattr(router, "start", lambda worker: None)
        monkeypatch.setattr(router.external, "call", fake)
        assert await router.call(None, "get_walk_routes") == "get_walk_routes"
        assert not router.household.reset.is_set()
        assert router.external.allowed.isdisjoint(router.household.allowed)

    asyncio.run(run())


def test_cold_start_uses_only_authenticated_projection(monkeypatch):
    from app.bridge import ToolRouter

    router = ToolRouter()
    monkeypatch.setattr(router, "start", lambda worker: None)

    def rpc(req):
        assert req.headers["Authorization"] == "Bearer test"
        assert req.url.path == "/rest/v1/rpc/food_home"
        return httpx.Response(
            200,
            json=dict(
                ledger=["private"],
                spent=99,
                preferences={},
                stock=[dict(name="test", quantity=1, unit="개", id="private")],
            ),
        )

    async def run():
        async with httpx.AsyncClient(
            transport=httpx.MockTransport(rpc),
            base_url="https://test.invalid",
            headers={"Authorization": "Bearer test"},
        ) as c:
            assert (await router.call((None, c), "get_budget"))["stock"] == []
            stock = await router.call((None, c), "get_inventory")
            assert "private" not in str(stock) and stock["spent"] == 99
            with pytest.raises(HTTPException):
                await router.call((None, c), "confirm_food")

    asyncio.run(run())
