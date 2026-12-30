import asyncio
import json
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
            assert "frame-ancestors 'none'" in index.headers["content-security-policy"]
            assert "<title>홈토리 · 새 채팅</title>" in index.text
            assert 'id="headerHome" title="새 채팅">홈토리' in index.text
            # The loading gate covers both following siblings during session restore.
            boot = index.text.index('id="boot"')
            assert boot < index.text.index("<main>") < index.text.index('id="drawer"')
            assert 'role="status"' in index.text[boot : index.text.index("<main>")]
            talk = index.text.split('id="talk"', 1)[1].split("</section>", 1)[0]
            assert talk.index('id="messages"') < talk.index('id="choicePanel"')
            assert talk.index('id="choiceList"') < talk.index('id="ask"')
            assert talk.count("<textarea") == 1
            assert (
                "홈토리 로그인" in index.text
                and 'aria-label="홈토리 메뉴"' in index.text
            )
            for path in ("/static/site.js", "/static/house.js"):
                script = (await c.get(path)).text
                assert "홈토리" in script and "차곡" not in script
            assert 'id="calendar"' in index.text and 'href="#calendar"' in index.text
            assert 'id="openCamera"' in index.text and 'id="cameraView"' in index.text
            assert 'id="photo" type="file"' in index.text
            assert "data-ask" not in index.text and 'id="clearFridge"' in index.text
            assert index.text.count('aria-controls="drawer"') == 1
            assert '<div class="columns" hidden>' in index.text
            drawer = index.text.split('<dialog id="drawer"', 1)[1].split(
                "</dialog>", 1
            )[0]
            assert "#today" not in drawer and "오늘의 살림" not in index.text
            assert "식재료 캘린더" not in drawer
            assert drawer.index("#calendar") < drawer.index("journalMenu")
            assert "메뉴 순서 변경" not in drawer
            assert 'id="editMenu"' not in drawer
            assert '<template id="menuSettings">' in index.text
            assert 'id="editMenu"' in index.text
            assert index.text.index("/static/menu.js") < index.text.index(
                "/static/house.js"
            )
            assert "토리와 대화" not in drawer and "새 채팅" in drawer
            assert 'id="newChat"' in drawer and 'data-menu-key="#home"' in drawer
            for route in ("fridge", "money", "calendar"):
                assert f'href="#{route}"' in drawer
            assert drawer.index("brandHome") < drawer.index("mainNav")
            assert drawer.index('id="recent"') < drawer.index('id="nickname"')
            assert drawer.index('id="nickname"') < drawer.index('id="settingsOpen"')
            assert "고객센터" not in drawer and "drawerAccount" not in drawer
            house = (await c.get("/static/house.js")).text
            settings = house.split("function settings()", 1)[1].split(
                "function help()", 1
            )[0]
            assert 'action("고객센터", help)' in settings
            assert 'action("로그아웃", logout)' in settings
            assert "#walk" not in index.text and "walk.js" not in index.text
            assert (await c.post("/external/walk")).status_code == 404
            for file in [
                "site.js",
                "pantry.js",
                "calendar.js",
                "menu.js",
                "house.js",
                "site.css",
                "MenuInfo.svg",
                "ActiveAcorn.svg",
                "ActiveChat.svg",
                "ActiveFridge.svg",
                "Bag.svg",
                "Cafe.svg",
                "Clock.svg",
                "Cook.svg",
                "DiaryMic.svg",
                "EntrySlip.svg",
                "FoodMandarin.svg",
                "Meal.svg",
                "Pencil.svg",
                "ScanCamera.svg",
                "ScanPhoto.svg",
                "Transit.svg",
                "Trend.svg",
                "Wallet.svg",
                "WalletTori.png",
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

            async def rpc(token, method, args=None):
                if method == "food_home":
                    return {"preferences": {}, "spent": 0, "ledger": [], "stock": []}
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


def test_web_budgets_preserve_profile_and_roll_over(monkeypatch):
    settings = {"weekly": 50000, "likes": "두부", "_chat_v1": {"오븐": "없음"}}
    saved = settings.copy()
    day = date(2027, 1, 1)
    monkeypatch.setattr(rotation, "today", lambda: day)

    def upstream(req):
        name = req.url.path.rsplit("/", 1)[-1]
        data = json.loads(req.content)
        if name == "meal_memory":
            saved.clear()
            saved.update(data["p"])
            return httpx.Response(204)
        if name == "food_home":
            return httpx.Response(
                200,
                json={"preferences": saved, "stock": [], "spent": 1300, "ledger": []},
            )
        assert name == "expense_period"
        return httpx.Response(
            200,
            json=[
                {
                    "day": d,
                    "merchant": "마트",
                    "fixed": False,
                    "lines": [{"amount": amount, "food": False, "name": "세제"}],
                }
                for d, amount in [("2026-12-31", 2700), ("2027-01-01", 3000)]
                if data["first_day"] <= d <= data["last_day"]
            ],
        )

    async def run():
        nonlocal day
        route = "/web/budgets"
        payload = {"as_of": str(day), "monthly": 100000, "weekly": 0}
        async with (
            httpx.AsyncClient(
                transport=httpx.MockTransport(upstream), base_url="https://db.invalid"
            ) as db,
            httpx.AsyncClient(
                transport=httpx.ASGITransport(app=app), base_url="http://test"
            ) as c,
        ):
            assert (await c.post(route, json=payload)).status_code == 401
            ctx = (uuid4(), db)
            monkeypatch.setitem(app.dependency_overrides, session.current, lambda: ctx)
            for invalid in [-1, 1.1, True, 1000000000]:
                assert (
                    await c.post(route, json=payload | {"monthly": invalid})
                ).status_code == 422
            assert (await c.post(route, json=payload)).json() is True
            report = (await c.get("/web/expenses/month")).json()
            assert report["total"] == 3000 and report["week_total"] == 5700
            assert report["week_start"] == "2026-12-28"
            assert report["budgets"] == {"monthly": 100000, "weekly": 0}
            assert report["recent"]["weekly"] == 50000
            assert (await food.home(ctx))["preferences"] == {
                "weekly": 50000,
                "likes": "두부",
            }
            await food.preferences(food.Preferences(weekly=50000, likes="두부"), ctx)
            assert saved["_chat_v1"] == settings["_chat_v1"]
            day = date(2027, 1, 4)
            assert (await c.post(route, json=payload)).status_code == 409
            report = (await c.get("/web/expenses/month")).json()
            assert report["budgets"] == {"monthly": 100000}
            assert report["week_total"] == 0
            day = date(2027, 2, 1)
            assert (await c.get("/web/expenses/month")).json()["budgets"] == {}
            clear = {"as_of": str(day), "monthly": None, "weekly": None}
            assert (await c.post(route, json=clear)).json() is True
            assert saved == settings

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
