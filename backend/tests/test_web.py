import asyncio
from datetime import date
from uuid import uuid4

import httpx
import pytest
from pydantic import ValidationError

from app import dialogue, food, rotation, session
from app.main import app


def test_web_routes(monkeypatch):
    async def run():
        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="http://test"
        ) as c:
            index = await c.get("/")
            assert (
                "차곡" in index.text
                and "frame-ancestors 'none'" in index.headers["content-security-policy"]
            )
            assert 'id="calendar"' in index.text and 'href="#calendar"' in index.text
            assert "data-ask" not in index.text and 'id="clearFridge"' in index.text
            assert index.text.count('aria-controls="drawer"') == 1
            assert '<div class="columns" hidden>' in index.text
            drawer = index.text.split('<dialog id="drawer"', 1)[1].split(
                "</dialog>", 1
            )[0]
            for route in ("home", "today", "fridge", "money", "calendar"):
                assert f'href="#{route}"' in drawer
            for action in ("journalMenu", "helpOpen", "settingsOpen", "drawerAccount"):
                assert f'id="{action}"' in drawer
            assert "#walk" not in index.text and "walk.js" not in index.text
            assert (await c.post("/external/walk")).status_code == 404
            for file in [
                "site.js",
                "pantry.js",
                "calendar.js",
                "house.js",
                "site.css",
                "MenuInfo.svg",
                "HouseMark.png",
                "Tori.png",
                "Eggs.png",
                "Tofu.png",
            ]:
                assert (await c.get("/static/" + file)).status_code == 200
            assert (await c.get("/static/session.py")).status_code == 404
            assert (await c.get("/web/home")).status_code == 401

            async def home(ctx):
                assert ctx == "authorised"
                return {
                    "preferences": {"weekly": 10000, "likes": "secret"},
                    "spent": 11000,
                    "stock": [
                        {"name": "두부", "id": "stock-id", "revision": "rev1"},
                        {"name": "계란"},
                    ],
                    "ledger": [{"merchant": "마트", "id": "hidden", "total": 1000}] * 5,
                }

            monkeypatch.setattr(food, "home", home)
            monkeypatch.setitem(
                app.dependency_overrides, session.current, lambda: "authorised"
            )
            short = await c.get("/web/home?q=두부&short=true")
            assert "secret" not in short.text and "hidden" not in short.text
            data = short.json()
            assert (
                data["stock"][0]["id"] == "stock-id"
                and data["stock"][0]["revision"] == "rev1"
            )
            assert data["remaining"] == -1000 and len(data["ledger"]) == 3
            assert [s["name"] for s in data["stock"]] == ["두부"]
            assert len((await c.get("/web/home")).json()["ledger"]) == 5

    asyncio.run(run())


def test_wallet_month(monkeypatch):
    async def run():
        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="http://test"
        ) as c:
            route = "/web/expenses/month"
            assert (await c.get(route)).status_code == 401
            monkeypatch.setitem(
                app.dependency_overrides, session.current, lambda: ("user", "token")
            )
            monkeypatch.setattr(rotation, "today", lambda: date(2028, 2, 29))
            rows = [
                {
                    "day": "2028-02-29",
                    "fixed": False,
                    "merchant": "마트",
                    "id": "private",
                    "lines": [
                        {"name": "우유", "amount": 2300, "food": True, "id": "private"},
                        {"name": "세제", "amount": 5100, "food": False},
                    ],
                }
            ] * 31

            async def rpc(token, method, args):
                assert token == "token" and method == "expense_period"
                assert args == {"first_day": "2028-02-01", "last_day": "2028-02-29"}
                return rows

            monkeypatch.setattr(food, "rpc", rpc)
            result = await c.get(route)
            data = result.json()
            assert "private" not in result.text
            assert data["total"] == 7400 * 31
            assert data["categories"] == [["생활용품", 5100 * 31], ["식비", 2300 * 31]]
            assert len(data["expenses"]) == 31
            assert data["expenses"][0]["lines"][0] == {"name": "우유", "amount": 2300}
            rows.clear()
            empty = (await c.get(route)).json()
            assert (
                empty["total"] == 0 and empty["expenses"] == empty["categories"] == []
            )

    asyncio.run(run())


def test_exam_equivalence():
    for total in range(1, 125):
        for width in range(1, 35):
            expected = (
                [(i, min(i + width, total)) for i in range(0, total, width)]
                if width < total <= 12 * width
                else []
            )
            assert dialogue.time_slots(total, width) == expected
    rows = [dict(name=str(i), days_left=i % 2) for i in range(10)]
    assert rotation.priority(rows) == ["0", "2", "4", "6"]
    assert rotation.priority([]) == []
    assert rotation.priority(rotation.ranked([{"name": "우유", "days_left": -1}])) == []
    assert (
        food.Dashboard(dict(stock=[], spent=0, preferences={}, ledger=[])).view()[
            "remaining"
        ]
        is None
    )


def test_exam_purchase_contract():
    data = dict(
        request_id=str(uuid4()),
        merchant="상점",
        day="2026-12-24",
        items=[dict(name="두부", amount=500, unit="모", quantity=0.125)] * 2,
        total=1000,
    )
    assert food.Purchase(**data).line_totals() == (1000, True)
    with pytest.raises(ValidationError):
        food.Purchase(**(data | {"total": 999}))
    data["items"][0]["quantity"] = 0.0009
    with pytest.raises(ValidationError):
        food.Purchase(**data)


def test_dashboard_search_ignores_spaces():
    dashboard = food.Dashboard(
        dict(
            stock=[
                {"name": "저지방 우유"},
                {"name": "저지방우유"},
                {"name": "두부"},
            ],
            spent=0,
            preferences={},
            ledger=[],
        )
    )

    assert len(dashboard.view("저지방우유")["stock"]) == 2
    assert len(dashboard.view("저지방 우유")["stock"]) == 2
    assert len(dashboard.view("두부")["stock"]) == 1
    assert len(dashboard.view("")["stock"]) == 3
