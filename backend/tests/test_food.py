import asyncio
import base64
import json
from datetime import UTC, datetime
from uuid import uuid4

import httpx
import pytest
from pydantic import ValidationError

from app import food, harness, session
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
                assert "고수" in calls[-1] and "22000" in calls[-1]
            r = await client.post(
                "/chat", json={"request_id": str(uuid4()), "message": "재고"}
            )
            assert "미조리" in r.text and len(calls) == 3

    asyncio.run(run())
