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

    async def cook(message):
        calls.append(message)
        return harness.Recipe(
            title="두부 소면",
            minutes=10,
            available=["소면", "두부"],
            extra=[],
            prepare="준비",
            cook="삶기",
            finish="담기",
        ).as_card(), {}

    tools = []

    async def read(ctx, name):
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
            for action in ("cook", "delivery"):
                r = await client.post(
                    "/chat", json={"request_id": str(uuid4()), "action": action}
                )
                assert "두부 소면" in r.text
                if action == "cook":
                    assert "event: text_delta" not in r.text
                    card = json.loads(
                        r.text.split("event: component\ndata: ")[1].splitlines()[0]
                    )
                    assert card["data"]["recipe"]["minutes"] == 10
                    assert card["message"].splitlines()[-3:] == [
                        "1. 준비",
                        "2. 삶기",
                        "3. 담기",
                    ]
                assert "고수" in calls[-1] and "22000" in calls[-1]
            r = await client.post(
                "/chat", json={"request_id": str(uuid4()), "message": "재고"}
            )
            assert "미조리" in r.text and len(calls) == 3
            assert tools == ["get_inventory", "get_budget", "get_inventory"]

    asyncio.run(run())


def test_recipe_contract(monkeypatch):
    recipe = dict(
        title="계란밥",
        minutes=10,
        available=["즉석밥", "계란"],
        extra=[],
        prepare="밥을 데워요.",
        cook="계란을 익혀요.",
        finish="밥에 올려요.",
    )
    calls = []

    def respond(req):
        body = json.loads(req.content)
        calls.append(body)
        assert body["max_completion_tokens"] == 300
        shape = body["response_format"]["json_schema"]
        assert shape["strict"] and not shape["schema"]["additionalProperties"]
        assert set(shape["schema"]["required"]) == set(recipe)
        return httpx.Response(
            200,
            json={
                "choices": [
                    {
                        "finish_reason": "stop",
                        "message": {"content": json.dumps(recipe)},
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
    card, usage = asyncio.run(harness.cook_recipe("요리"))
    assert len(calls) == 1 and usage["completion_tokens"] == 85
    assert card.data == {"recipe": recipe}
    assert (
        card.message.startswith("계란밥 · 약 10분")
        and "추가 재료  없음" in card.message
    )
    for patch in (
        {"minutes": 0},
        {"cook": " "},
        {"title": "두 줄\n메뉴"},
        {"extra": [""]},
        {"untrusted": "yes"},
    ):
        with pytest.raises(ValidationError):
            harness.Recipe.model_validate(recipe | patch)
