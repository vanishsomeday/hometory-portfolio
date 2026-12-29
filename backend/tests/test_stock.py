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


def test_storage_estimates_minimize_data_and_validate(monkeypatch):
    monkeypatch.setenv("OPENAI_API_KEY", "test")
    requests = []

    async def predict(message, system, schema):
        requests.append(message)
        return schema(days=[7, 999]), {}

    monkeypatch.setattr(harness, "structured", predict)
    items = [food.EstimateItem(name=n, location="냉장고") for n in ["사과", "우유"]]
    assert asyncio.run(food.estimates(items, None)) == {"days": [7, 0]}
    assert "사과" in requests[0] and "amount" not in requests[0]
    assert asyncio.run(food.estimates(items[:1], None)) == {"days": [0]}


def test_estimate_is_not_a_label_and_stays_fixed():
    item = dict(
        name="계란",
        location="냉장고",
        purchased_at="2026-11-04",
        expiry_date="2026-12-29",
        expiry_type="estimate",
    )
    first = rotation.dated(item, date(2026, 12, 24))
    second = rotation.dated(item, date(2026, 12, 25))
    # A stale estimate cannot overrule the receipt form's 21-day limit.
    assert first["estimated"] and first["days_left"] == -29
    assert second["estimated"] and second["days_left"] == -30
    earlier = item | dict(expiry_date="2026-11-12")
    assert rotation.dated(earlier, date(2026, 11, 11))["days_left"] == 1
    assert not rotation.dated(item | dict(expiry_type="label"), date(2026, 12, 25))[
        "estimated"
    ]


def test_old_receipt_estimates_do_not_reenter_recipe_stock():
    day = date(2026, 12, 29)
    stale = dict(
        name="두부 300g",
        location="냉장고",
        purchased_at="2015-11-03",
        expiry_date="2026-12-31",
        expiry_type="estimate",
        quantity=1,
        unit="모",
    )
    unknown = stale | dict(name="채소")
    checked = unknown | dict(expiry_type="check", purchased_at="2026-12-24")
    assert rotation.dated(stale, day)["check_date"] == "2015-11-06"
    assert rotation.dated(unknown, day)["expiry_type"] == "check"
    assert rotation.dated(checked, day)["check_date"] == "2026-12-24"
    assert (
        rotation.dated(unknown | dict(purchased_at="2026-12-29"), day)["days_left"] == 2
    )
    assert rotation.dated(stale | dict(expiry_type="label"), day)["days_left"] == 2
    assert stale["expiry_date"] == "2026-12-31"
    assert not rotation.ranked(
        [rotation.dated(row, day) for row in (stale, unknown, checked)]
    )


def test_old_and_new_receipt_payloads(monkeypatch):
    payloads = []

    async def save(client, name, body):
        payloads.append(body["p"]["items"][0])
        return str(uuid4())

    monkeypatch.setattr(food, "rpc", save)

    def commit(**fields):
        line = food.Line(
            name="두부",
            quantity=1,
            unit="모",
            amount=0,
            food=True,
            stock=True,
            **fields,
        )
        purchase = food.Purchase(
            request_id=uuid4(), merchant="test", total=0, day=date.today(), items=[line]
        )
        asyncio.run(food.confirm(purchase, (None, None)))

    commit()
    commit(expiry_date="2027-01-01", expiry_type="estimate")
    assert "expiry_date" not in payloads[0] and payloads[1]["expiry_type"] == "estimate"


def test_missing_receipt_estimates_use_purchase_day_without_extending_dates():
    day = date(2026, 12, 29)
    lot = dict(name="두부 300g", location="냉장고", purchased_at="2026-12-26")
    assert rotation.dated(lot, day)["days_left"] == 0
    assert rotation.dated(lot | dict(opened_at="2026-12-28"), day)["days_left"] == 0
    assert rotation.dated(lot | dict(name="다진 소고기"), day)["days_left"] == -2
    assert rotation.dated(lot | dict(name="삶은달걀"), day)["days_left"] == 4
    assert "check_date" not in rotation.dated(lot | dict(location="실온"), day)
    assert "check_date" not in rotation.dated(lot | dict(purchased_at=None), day)
