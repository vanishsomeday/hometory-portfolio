import asyncio
import json
from datetime import date

import httpx
import pytest
from fastapi import HTTPException

from app import chat, main
from app import external as e


@pytest.fixture(autouse=True)
def isolate(monkeypatch):
    for key in e.KEYS:
        monkeypatch.delenv(key, raising=False)
    monkeypatch.setattr(e, "cache", {})


def run(handler, fn, *args):
    async def call():
        async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as client:
            return await fn(client, "test", *args)

    return asyncio.run(call())


def envelope(rows):
    return httpx.Response(
        200,
        json={
            "response": {
                "header": {"resultCode": "00"},
                "body": {"items": {"item": rows}, "totalCount": len(rows)},
            }
        },
    )


def test_retail():
    p = e.Price(
        day=date(2026, 12, 23),
        category=200,
        region="서울",
        name="양파",
        variety="양파",
        grade="상",
        grams=500,
        amount=1200,
    )

    def handler(r):
        args = r.url.params
        assert (
            args["cond[exmn_ymd::GTE]"] == "20261216"
            and args["cond[sgg_cd::EQ]"] == "1101"
        )
        assert "1200" not in str(r.url) and r.url.path.endswith("/periodRetail/price")
        row = dict(
            item_nm="양파",
            vrty_nm="양파",
            grd_nm="상",
            unit="kg",
            exmn_ymd="20261222",
            exmn_dd_cnvs_prc="2,800",
            mrkt_cd="a",
            sgg_cd="1101",
        )
        return envelope(
            [
                row,
                row,
                row | dict(mrkt_cd="b", exmn_dd_cnvs_prc="3200"),
                row | dict(unit="망", mrkt_cd="c"),
                row | dict(grd_nm="중", mrkt_cd="d"),
                row | dict(vrty_nm="기타", mrkt_cd="e"),
                row | dict(exmn_ymd="20261221", mrkt_cd="f"),
            ]
        )

    assert run(handler, e.retail, p, p.day) == [
        dict(reference=3000, paid=2400, percent=-20, difference=-300, day="2026-12-22")
    ]

    broad = p.model_copy(update={"category": None, "grade": "", "variety": ""})
    candidates = run(handler, e.retail, broad, p.day)
    assert {(q["variety"], q["grade"], q["difference"]) for q in candidates} == {
        ("양파", "상", -300),
        ("양파", "중", -200),
        ("기타", "상", -200),
    }
    assert run(handler, e.retail, broad.model_copy(update={"name": "파"}), p.day) == []


def test_month(monkeypatch):
    monkeypatch.setitem(e.MONTHLY["months"], "09", ["감", "무"])

    def handler(r):
        assert r.url.params["srchMonth"] == "09" and r.url.params["srchFdmtNm"] == "감"
        return envelope([{"fdmtNm": "감"}])

    result = run(handler, e.seasonal, date(2026, 9, 1))
    assert result["confirmed"] == ["감"]
    items = result["items"]

    async def call(ctx, name, **kw):
        if name == "get_monthly_foods":
            return dict(status="ok", items=items)
        return {"stock": [{"name": "무"}]}

    monkeypatch.setattr(main.bridge, "call", call)
    assert asyncio.run(main.month(None))["items"] == ["감"]
    assert items == ["감", "무"]


def test_refs(monkeypatch):
    def handle(r):
        assert r.url.path.endswith("RCP_PARTS_DTLS=두부")
        return httpx.Response(
            200,
            json={
                "COOKRCP01": {
                    "row": [
                        dict(RCP_NM="참고", RCP_WAY2="찌기", RCP_PARTS_DTLS="두부 100g")
                    ]
                }
            },
        )

    refs = run(handle, e.recipes, "두부")
    assert refs[0]["parts"] == "두부 100g"
    monkeypatch.setenv("FOODSAFETY_KEY", "fixture")

    async def call(ctx, name, params):
        assert params == {"ingredient": "두부"}
        if ctx:
            raise HTTPException(503)
        return {"items": refs}

    monkeypatch.setattr(chat.bridge, "call", call)
    stock = [{"name": "두부"}]
    assert "찌기" in asyncio.run(chat.with_recipes(None, "질문", stock))
    assert asyncio.run(chat.with_recipes(True, "질문", stock)) == "질문"


def test_walk():
    legs = []

    times = iter([2300, 2200, 900, 901, 830, 870])

    def handler(r):
        assert r.method == "POST"
        q = json.loads(r.content)
        a, b = (q["startX"], q["startY"]), (q["endX"], q["endY"])
        legs.append((a, b))
        seconds = next(times, 2250)
        return httpx.Response(
            200,
            json={
                "features": [
                    {
                        "properties": {
                            "totalTime": seconds,
                            "totalDistance": 400,
                            "description": f"{a}에서 {b} 방향으로 직진",
                        }
                    }
                ]
            },
        )

    request = e.Walk(minutes=30, lon=129, lat=37)
    trips = run(handler, e.walking, request)
    assert len(legs) == 6 and all((b, a) in legs for a, b in legs)
    assert [t["minutes"] for t in trips] == [29] and trips[0]["meters"] == 800
    assert trips[0]["seconds"] == 1700
    assert trips[0]["outbound"] and trips[0]["inbound"]
    assert run(handler, e.walking, request) == []
    assert not e.cache


def test_disabled():
    for kind in ("KAMIS", "NONGSARO", "TMAP", "FOODSAFETY"):
        assert asyncio.run(e.lookup(kind, {})) == {
            "status": "unconfigured",
            "items": [],
        }


def test_seasonal_fallback(monkeypatch):
    async def fail(*args):
        raise httpx.ReadTimeout("test")

    monkeypatch.setattr(e, "seasonal", fail)
    monkeypatch.setenv("DATA_GO_KR_KEY", "fixture")
    r = asyncio.run(e.lookup("NONGSARO", {}))
    assert (
        r["status"] == "snapshot" and r["items"] and r["as_of"] and not r["confirmed"]
    )
    assert not e.cache


def test_walk_map_and_custom_turn():
    calls = []

    def handler(r):
        q = json.loads(r.content)
        a = [q["startX"], q["startY"]]
        b = [q["endX"], q["endY"]]
        calls.append((a, b))
        mid = [a[0], b[1]]
        return httpx.Response(
            200,
            json={
                "features": [
                    {"properties": {"totalTime": 800, "totalDistance": 920}},
                    {"geometry": {"type": "LineString", "coordinates": [a, mid]}},
                    {"geometry": {"type": "LineString", "coordinates": [mid, b]}},
                ]
            },
        )

    params = dict(lat=37, lon=127, minutes=30)
    first = run(handler, e.walking, e.Walk(**params, heading=0))
    second = run(handler, e.walking, e.Walk(**params, heading=3))
    assert len(calls) == 8
    assert {t["name"] for t in first}.isdisjoint(t["name"] for t in second)
    calls.clear()
    (trip,) = run(
        handler, e.walking, e.Walk(**params, waypoint={"lat": 37.01, "lon": 127.02})
    )
    start, turn = [127, 37], [127.02, 37.01]
    assert calls == [(start, turn), (turn, start)]
    assert len(trip["outLines"]) == 2
    assert trip["outLines"][0][0] == trip["backLines"][-1][-1] == tuple(start)
    assert trip["outLines"][-1][-1] == trip["backLines"][0][0] == tuple(turn)
    assert not e.cache
    with pytest.raises(ValueError):
        e.Walk(**params, waypoint={"lat": 37})
    with pytest.raises(ValueError):
        e.Walk(**params, heading=8)
