import asyncio
import json
from datetime import date, timedelta
from uuid import uuid4

import httpx

from app import (
    chat,
    dialogue,
    food,
    harness,
    house_answers,
    household,
    profile_store,
    restock,
    session,
)
from app.bridge import bridge
from app.main import app

TODAY = date(2026, 12, 29)


def history(name="계란", ages=(21, 14, 7)):
    return [
        dict(
            ingredient_name=name,
            purchased_at=(TODAY - timedelta(days=age)).isoformat(),
            transaction_items=dict(quantity=10, unit="개"),
        )
        for age in ages
    ]


def forecast(rows, stock=(), **prefs):
    return restock.rank({"preferences": prefs, "stock": stock}, rows, TODAY)[
        "suggestions"
    ]


def test_low_and_empty_are_distinct_and_units_never_mix():
    eggs = {"name": "달걀", "quantity": 2, "unit": "개"}
    assert "없어요" in forecast(history())[0]["reason"]
    assert "2개 남았어요" in forecast(history(), [eggs])[0]["reason"]
    assert not forecast(history(), [eggs, eggs])
    assert not forecast(history(), [eggs | {"unit": "판"}])
    assert not forecast(history(), [eggs | {"name": "우유"}] * 300)
    assert not forecast(history(), avoid="새우, 달걀")


def test_coalesce_days_reject_invalid_stale_and_recent():
    for ages in [(7, 7, 14), (21, 14, 7, 0), (90, 83, 76), (14, 7, -1), (14, 7, 200)]:
        assert not forecast(
            history(ages=ages) + [history()[0] | {"purchased_at": "invalid"}]
        )
    assert "7일마다" in forecast(history() + history("달걀"))[0]["reason"]


def test_frequency_preference_and_cap():
    rows = (
        history("우유", (35, 28, 21, 14, 7))
        + history("가지")
        + history("계란")
        + history("양파")
    )
    assert [r["name"] for r in forecast(rows, likes="양파")] == ["우유", "양파", "가지"]


def test_actions_shared_with_chat_and_preference_writes(monkeypatch):
    monkeypatch.setattr(restock.rotation, "today", lambda: TODAY)
    prefs = {
        profile_store.FIELD: {"오븐": "없음"},
        profile_store.WALLET: {"weekly": ["2026-12-28", 0]},
    }
    initial = prefs.copy()

    def handler(req):
        assert req.headers["authorization"] == "Bearer mock"
        if req.url.path == "/rest/v1/rpc/chat_profile":
            return httpx.Response(404, text="PGRST202")
        if req.url.path == "/rest/v1/inventory_lots":
            assert (
                req.method == "GET"
                and "transaction_items!inner" in req.url.params["select"]
            )
            return httpx.Response(200, json=history())
        if req.url.path == "/rest/v1/rpc/food_home":
            return httpx.Response(
                200, json={"stock": [], "preferences": prefs, "spent": 0}
            )
        assert req.url.path == "/rest/v1/rpc/meal_memory"
        prefs.clear()
        prefs.update(json.loads(req.content)["p"])
        return httpx.Response(204)

    async def read(ctx, name):
        assert name == "get_restock"
        return await household.direct_read(ctx[1], name, {})

    async def plan(prompt, system, schema):
        assert schema is dialogue.Decision and "get_restock" in system
        assert json.loads(prompt)["current"] == "오늘 장볼 때 뭐 사야 돼?"
        return schema.model_construct(
            tool="get_restock", dish=None, cooking_quote="", facts=[]
        ), {}

    monkeypatch.setattr(harness, "structured", plan)
    monkeypatch.setattr(bridge, "call", read)

    async def run():
        async with (
            httpx.AsyncClient(
                base_url="http://mock",
                headers={"Authorization": "Bearer mock"},
                transport=httpx.MockTransport(handler),
            ) as db,
            httpx.AsyncClient(
                base_url="http://test", transport=httpx.ASGITransport(app=app)
            ) as c,
        ):
            path = "/food/restock"
            assert (await c.get(path)).status_code == 401
            assert (
                await c.post(path, json={"name": "계란", "action": "list"})
            ).status_code == 401
            ctx = uuid4(), db
            app.dependency_overrides[session.current] = lambda: ctx

            async def change(action):
                r = await c.post(path, json={"name": "달걀", "action": action})
                assert r.json() is True
                return (await c.get(path)).json()

            assert (
                "계란"
                in (
                    await chat.respond(
                        harness.Input(
                            message="오늘 장볼 때 뭐 사야 돼?", request_id=uuid4()
                        ),
                        ctx,
                        asyncio.Queue(),
                        {},
                    )
                ).message
            )
            assert (await change("list"))["shopping"] == ["계란"]
            assert (await change("list"))["suggestions"] == []
            assert (
                "장보기 목록 · 계란"
                in (await house_answers.resolve("장보기 목록", ctx)).message
            )
            await profile_store.save_preferences(ctx, {"likes": "우유"}, food.rpc)
            assert profile_store.public_preferences(prefs) == {"likes": "우유"}
            assert (await change("later"))["hidden"] == ["계란"]
            assert restock.choices(prefs, TODAY + timedelta(days=7)) == {}
            assert (await change("mute"))["hidden"] == ["계란"]
            assert restock.choices(prefs, TODAY + timedelta(days=7)) == {"계란": "mute"}
            assert (await change("remove"))["suggestions"]
            assert prefs == initial | {"likes": "우유"}

    try:
        asyncio.run(run())
    finally:
        app.dependency_overrides.pop(session.current, None)


def test_remembered_avoidance_takes_priority_over_likes():
    home = {"stock": [], "preferences": {"likes": "달걀"}}
    assert not restock.rank(home, history("달걀"), TODAY, {"계란": "기피"})[
        "suggestions"
    ]
