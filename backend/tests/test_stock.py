import asyncio
from datetime import date
from uuid import uuid4

import httpx
import pytest
from pydantic import ValidationError

from app import chat, dialogue, food, harness, household, rotation


def test_correct_stock():
    item = dict(
        lot=uuid4(),
        revision=uuid4(),
        request_id=uuid4(),
        unit="개",
        quantity=3.5,
        expected=1,
    )
    for bad in (0, -1, 0.0001, 1000000):
        with pytest.raises(ValidationError):
            food.StockEdit(**(item | dict(quantity=bad)))

    async def run():
        def handle(req):
            assert req.url.path.endswith("/correct_stock")
            return httpx.Response(200, json=3.5)

        async with httpx.AsyncClient(
            transport=httpx.MockTransport(handle), base_url="https://db.invalid"
        ) as client:
            assert await food.edit_stock(food.StockEdit(**item), (uuid4(), client)) == {
                "remaining": 3.5
            }

    asyncio.run(run())


def test_expiry_and_priority(monkeypatch):
    day = date(2026, 12, 24)
    monkeypatch.setattr(rotation, "today", lambda: day)

    def row(name, **extras):
        return dict(name=name, quantity=1, unit="개", location="냉장고", **extras)

    stock = [
        row("간장"),
        row("계란", purchased_at="2026-12-04"),
        row("두부", opened_at="2026-12-22", expiry_date="2026-12-24"),
        row("생닭", purchased_at="2026-12-22"),
    ]
    items = [rotation.dated(s, day) for s in stock]
    assert items[1]["estimated"] and items[1]["days_left"] == 1
    assert not items[2]["estimated"]
    assert "check_date" not in items[0]
    assert "check_date" not in rotation.dated(stock[1] | dict(location="실온"), day)
    result = household.snapshot(dict(stock=stock, preferences={}, spent=0), True)
    ranked = rotation.ranked(result["stock"])
    assert [s["name"] for s in ranked] == ["두부", "계란", "간장"]
    assert "opened_at" not in ranked[0] and rotation.priority(ranked) == ["두부"]
    assert rotation.priority([stock[0]]) == []
    body = harness.Input(action="clear_fridge", request_id=uuid4())
    assert asyncio.run(dialogue.decide(body))[0].tool == "clear_fridge"


def test_priority_is_enforced():
    def option(name):
        return {"recipe": {"available": [name + " 1개"]}}

    card = harness.Card(
        type="recipe",
        message="추천",
        data={"options": [option(n) for n in ("두부", "계란", "두부", "소면")]},
    )
    assert len(chat.rotation_card(card, ["두부"]).data["options"]) == 2
    assert chat.rotation_card(card, ["계란"]).type == "chat"
