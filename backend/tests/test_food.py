import asyncio
import base64
import json
from datetime import UTC, datetime
from uuid import uuid4

import httpx
import pytest
from pydantic import ValidationError

from app import food, harness, session
from app.bridge import bridge
from app.main import app

snapshot = {
    "stock": [{"name": "소면 (미조리)", "quantity": 1, "unit": "보유분"}],
    "ledger": [{"merchant": "private"}],
    "preferences": {"likes": "두부", "avoid": "고수", "tools": "냄비", "weekly": 30000},
    "spent": 8000,
}


def test_read_only_and_context():
    assert "미조리" in food.direct("재고", snapshot).message
    assert "22,000" in food.direct("식비", snapshot).message
    prompt = food.prompt("메뉴 추천", snapshot)
    for word in ("두부", "고수", "냄비", "22000", "미조리"):
        assert word in prompt
    assert "private" not in prompt


def test_scan_needs_review():
    raw = {"items": [{"name": "두부", "quantity": None, "amount": None}]}
    assert food.Scan.model_validate(raw).items[0].quantity is None
    with pytest.raises(ValidationError):
        food.Purchase.model_validate(raw)
    item = {"name": "계란", "quantity": 10, "unit": "개", "amount": 5000}
    body = dict(
        request_id=uuid4(), day="2026-12-23", merchant="마트", items=[item], total=5000
    )
    assert food.Purchase(**body).total == 5000
    for patch in (
        {"total": 4000},
        {"items": [item | {"quantity": -1}]},
        {"items": []},
        {"user_id": "other"},
    ):
        with pytest.raises(ValidationError):
            food.Purchase(**(body | patch))


def test_food_routes(monkeypatch):
    uid = str(uuid4())
    rows = {}
    calls = []

    def handle(req):
        if req.url.path.endswith("/user"):
            return httpx.Response(
                200, json={"id": uid, "app_metadata": {"team5": True}}
            )
        if req.url.path.endswith("/food_home"):
            return httpx.Response(200, json=snapshot)
        if req.url.path.endswith("ai_usage_logs"):
            return httpx.Response(201)
        if req.method == "POST":
            body = json.loads(req.content)
            rows[body["request_key"]] = dict(
                body, id=str(uuid4()), created_at=datetime.now(UTC).isoformat()
            )
            return httpx.Response(201)
        assert req.url.params["user_id"] == "eq." + uid
        row = rows.get(req.url.params["request_key"][3:])
        if req.method == "PATCH":
            row.update(json.loads(req.content))
        return httpx.Response(200, json=[row] if row else [])

    def database(token=None):
        return httpx.AsyncClient(
            transport=httpx.MockTransport(handle),
            base_url="https://db.invalid",
            headers={"Authorization": "Bearer test"},
        )

    async def scan(jpeg):
        calls.append("scan")
        return {"items": [{"original": "두부"}]}, {}

    async def generate(message):
        calls.append(message)
        yield "kind", "chat"
        yield "text_delta", "두부 소면"

    async def cook(message, **kwargs):
        calls.append(message)
        dish = harness.Recipe(
            title="두부 소면",
            minutes=10,
            available=[
                dict(name="소면", amount="100g"),
                dict(name="두부", amount="반 모"),
            ],
            extra=[],
            steps=["준비", "삶기", "담기"],
        )
        return harness.recipe_choices(
            [dish, dish.model_copy(update={"title": "계란밥"})]
        ), {}

    tools = []

    async def read(ctx, name):
        if name == "get_chat_profile":
            return {}
        tools.append(name)
        return snapshot

    monkeypatch.setattr(bridge, "call", read)
    monkeypatch.setattr(harness, "cook_recipe", cook)
    monkeypatch.setattr(session, "database", database)
    monkeypatch.setattr(food, "database", database)
    monkeypatch.setattr(food, "recognize", scan)
    monkeypatch.setattr(harness, "generate", generate)
    monkeypatch.setenv("OPENAI_API_KEY", "mock")

    async def run():
        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="https://test.invalid"
        ) as client:
            assert (await client.get("/food")).status_code == 401
            client.headers["Authorization"] = "Bearer test"
            key = str(uuid4())
            image = {
                "request_id": key,
                "jpeg": base64.b64encode(
                    b"\xff\xd8\xff" + bytes(20) + b"\xff\xd9"
                ).decode(),
            }
            assert (
                await client.post("/receipts", json=image | {"jpeg": "bad" * 8})
            ).status_code == 422
            assert (await client.post("/receipts", json=image)).status_code == 202
            if food.tasks:
                await asyncio.gather(*food.tasks)
            assert (await client.post("/receipts", json=image)).json()[
                "status"
            ] == "completed"
            assert (await client.get("/receipts/" + key)).json()["result"]["items"][0][
                "original"
            ] == "두부"
            assert (await client.get("/receipts/" + str(uuid4()))).status_code == 404
            assert calls == ["scan"]
            r = await client.post(
                "/chat", json={"request_id": str(uuid4()), "action": "cook"}
            )
            assert "두부 소면" in r.text
            assert "event: text_delta" not in r.text
            card = json.loads(
                r.text.split("event: component\ndata: ")[1].splitlines()[0]
            )
            suggestions = card["data"]["options"]
            assert [x["label"] for x in suggestions] == ["두부 소면", "계란밥"]
            assert suggestions[0]["recipe"]["minutes"] == 10
            assert "고수" in calls[-1] and "22000" in calls[-1]
            r = await client.post(
                "/chat", json={"request_id": str(uuid4()), "message": "재고"}
            )
            assert "미조리" in r.text and len(calls) == 2
            assert tools == ["get_inventory", "get_inventory"]
            for text, tool, value in [
                ("냉장고", "get_inventory", "미조리"),
                ("이번 주 식비", "get_budget", "8,000원"),
            ]:
                r = await client.post(
                    "/chat",
                    headers={"X-Local-Only": "true"},
                    json={"request_id": str(uuid4()), "message": text},
                )
                assert value in r.text and tools[-1] == tool and len(calls) == 2

    asyncio.run(run())


def test_recipe_contract(monkeypatch):
    monkeypatch.setenv("OPENAI_MODEL", "gpt-4.1-mini")
    recipe = dict(
        title="계란밥",
        minutes=10,
        available=[dict(name="즉석밥", amount="1팩"), dict(name="계란", amount="1개")],
        extra=[],
        steps=["밥을 데워요.", "계란을 풀어요.", "계란을 익혀요.", "밥에 올려요."],
    )
    draft = dict(
        title=recipe["title"],
        common_name=None,
        minutes=recipe["minutes"],
        ingredients=recipe["available"],
        steps=recipe["steps"],
        unrequested_variation=False,
    )
    calls = []

    def respond(req):
        body = json.loads(req.content)
        calls.append(body)
        assert body["max_completion_tokens"] == 1500
        shape = body["response_format"]["json_schema"]
        assert shape["strict"] and not shape["schema"]["additionalProperties"]
        assert set(shape["schema"]["required"]) == {"first", "second", "more"}
        suggestion = shape["schema"]["$defs"]["RecommendedRecipe"]
        fields = suggestion["properties"]
        assert set(suggestion["required"]) == set(fields)
        assert {t["type"] for t in fields["common_name"]["anyOf"]} == {"string", "null"}
        assert "ingredients" in fields and not {"available", "extra"} & fields.keys()
        return httpx.Response(
            200,
            json={
                "choices": [
                    {
                        "finish_reason": "stop",
                        "message": {
                            "content": json.dumps(
                                {
                                    "first": draft,
                                    "second": draft | {"title": "달걀죽"},
                                    "more": None,
                                }
                            )
                        },
                    }
                ],
                "usage": {"completion_tokens": 85},
            },
        )

    factory = httpx.AsyncClient
    monkeypatch.setenv("OPENAI_API_KEY", "mock")
    monkeypatch.setattr(
        httpx,
        "AsyncClient",
        lambda **kw: factory(transport=httpx.MockTransport(respond), **kw),
    )
    stock = [{"name": item["name"], "quantity": 1} for item in draft["ingredients"]]
    card, usage = asyncio.run(harness.cook_recipe("요리", stock=stock))
    assert len(calls) == 1 and usage["completion_tokens"] == 85
    rendered = card.data["options"][0]["recipe"]
    assert rendered["available"] == ["즉석밥 1팩", "계란 1개"]
    for raw, expected in [
        ("즉석밥두부덮밥", "두부덮밥"),
        ("즉석밥 계란덮밥", "계란덮밥"),
        ("두부덮밥", "두부덮밥"),
    ]:
        dish = harness.Recipe.model_validate(recipe | dict(title=raw))
        option = harness.recipe_choices([dish, harness.Recipe(**recipe)]).data[
            "options"
        ][0]
        assert option["recipe"]["title"] == option["label"] == expected
        assert "즉석밥 1팩" in option["recipe"]["available"]
    assert rendered["steps"] == recipe["steps"]
    assert rendered["cook"] == "계란을 풀어요.\n계란을 익혀요."
    assert rendered["finish"] == recipe["steps"][-1]
    assert card.data["options"][1]["label"] == "달걀죽"
    with pytest.raises(harness.ProviderError):
        harness.recipe_choices([harness.Recipe(**recipe)] * 2)
    for patch in (
        {"minutes": 0},
        {"steps": ["준비", " "]},
        {"steps": ["준비"]},
        {"title": "두 줄\n메뉴"},
        {"extra": [""]},
        {"extra": [dict(name="기름", amount=" ")]},
        {"untrusted": "yes"},
    ):
        with pytest.raises(ValidationError):
            harness.Recipe.model_validate(recipe | patch)


def test_budget_and_quantity_limits():
    assert (
        "예산 초과 1,000원" in food.direct("식비", snapshot | {"spent": 31000}).message
    )
    keys = {"request_id": uuid4(), "lot": uuid4()}
    assert food.Consumption(**keys, amount=1.001).amount == 1.001
    for q in (True, 0, 1.0001, "1", 1000000):
        with pytest.raises(ValidationError):
            food.Consumption(**keys, amount=q)
