import asyncio
from uuid import uuid4

import pytest
from fastapi import HTTPException
from pydantic import ValidationError

from app import chat, dialogue, harness
from app import photo_inspection as photos
from app import workflows as w


def test_proposal_no_write(monkeypatch):
    calls = []

    async def structured(message, system, schema):
        calls.append(schema)
        return schema.model_construct(
            tool="stock_proposal",
            facts=[],
            changes=[
                chat.stock_proposals.Suggestion(
                    name="두부", kind="use", quantity=0.5, unit="모", location=""
                )
            ],
        ), {}

    monkeypatch.setattr(harness, "structured", structured)
    body = harness.Input(request_id=uuid4(), message="두부 반 모 썼어")
    card = asyncio.run(chat.respond(body, None, asyncio.Queue(), {}))
    assert calls == [dialogue.Decision]
    assert card.type == "confirmation" and card.data["changes"][0]["quantity"] == 0.5


def test_batch_rejects_invalid():
    line = dict(name="계란", kind="use", quantity=1, unit="개", location="")
    for change in [
        {},
        {"lot": uuid4(), "revision": uuid4(), "expected": 0.5},
        {"kind": "add", "quantity": -1},
        {"kind": "add", "quantity": 0.0001},
    ]:
        with pytest.raises(ValidationError):
            w.Batch(request_id=uuid4(), items=[line | change])


def test_image_validation():
    with pytest.raises(HTTPException) as e:
        asyncio.run(photos.inspect(photos.Picture(kind="package", jpeg="A" * 20), None))
    assert e.value.status_code == 422


def test_dates():
    with pytest.raises(HTTPException) as e:
        asyncio.run(
            w.expenses(w.Period(first_day="2027-01-01", last_day="2026-01-01"), None)
        )
    assert e.value.status_code == 422


@pytest.mark.parametrize("kind", ["fridge", "package", "issue"])
def test_inspection_is_read_only(monkeypatch, kind):
    import base64

    async def recognize(jpeg, prompt, schema):
        if kind == "issue":
            return schema(observation="수전"), {}
        return schema(items=[dict(name="우유", unit="팩", quantity=None)]), {}

    monkeypatch.setattr(photos.food, "recognize", recognize)
    body = photos.Picture(
        kind=kind,
        jpeg=base64.b64encode(bytes.fromhex("ffd8ff" + "00" * 12 + "ffd9")).decode(),
    )
    result = asyncio.run(photos.inspect(body, None))
    if kind == "issue":
        assert result.observation == "수전"
    else:
        assert result.items[0].quantity is None and result.items[0].kind == "add"
