import asyncio
from uuid import uuid4

import pytest

from app import chat, dialogue, food, food_units, harness, household, workflows
from app.answer_stream import sink
from app.photo_inspection import PhotoItem


def test_mixed_scan():
    for name, expected in [
        ("우유", "팩"),
        ("두부", "모"),
        ("계란", "개"),
        ("양파", "개"),
        ("깻잎", "묶음"),
        ("통조림과일", None),
    ]:
        line = food.ScannedItem(name=name, stock=True, quantity=2, unit="모")
        assert line.unit == expected and line.quantity == 2
        assert PhotoItem(name=name, unit="모").unit == (expected or "")
    assert food_units.suggestion("우유", "모", 2, "우유 900ml 2병") == "병"
    assert food_units.suggestion("달걀", "모", 15, "달걀 15구") == "개"
    assert food_units.suggestion("계란", "판") == "판"
    assert food_units.suggestion("두부", "g") == "g"
    row = dict(name="우유", quantity=3, unit="모")
    assert food_units.annotate(row)["unit_hint"] == "팩"
    assert (
        household.snapshot(dict(stock=[row], preferences={}, spent=0), True)["stock"][
            0
        ]["unit"]
        == "팩(추정)"
    )
    assert row["unit"] == "모"


def test_no_echo(monkeypatch):
    body = harness.Input(message="오늘 뭐 해?", request_id=uuid4())

    async def decide(body, profile):
        sink.get()("오늘")
        sink.get()(" 뭐 해?")
        return dialogue.Decision.model_construct(
            tool="none",
            answer=body.message,
            choices=None,
            request=body.message,
            dish=None,
            cooking_quote="",
        ).resolve(body), {}

    monkeypatch.setattr(dialogue, "decide", decide)
    q = asyncio.Queue()
    with pytest.raises(harness.ProviderError):
        asyncio.run(chat.respond(body, None, q, {}))
    assert q.empty()


def test_revise(monkeypatch):
    async def rpc(client, name, body):
        assert name == "revise_expense" and body["p"]["lines"][0]["name"] == "사과"
        return True

    monkeypatch.setattr(food, "rpc", rpc)
    body = workflows.Expense(
        id=uuid4(),
        edit_id=uuid4(),
        day="2026-12-27",
        merchant="마트",
        fixed=False,
        lines=[dict(id=uuid4(), name="사과", amount=3200, food=True)],
    )
    assert asyncio.run(workflows.revise(body, (None, None)))


def test_pending_receipt_keeps_quantity_and_original(monkeypatch):
    item = {
        "name": "우유",
        "unit": "모",
        "quantity": 2,
        "original": "우유 2병",
        "stock": True,
    }

    async def lookup(*args):
        return {"status": "completed", "result": {"items": [item]}}

    monkeypatch.setattr(food, "lookup", lookup)
    result = asyncio.run(food.receipt(uuid4(), None))
    assert result["result"]["items"] == [item | {"unit": "병"}]
    assert item["unit"] == "모"
