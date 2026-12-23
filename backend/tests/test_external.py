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

    def handler(r):
        if r.method == "GET":
            rows = [
                dict(name=str(i) + "공원", frontLon=str(i), frontLat="37")
                for i in (126, 127, 128)
            ]
            return httpx.Response(200, json={"searchPoiInfo": {"pois": {"poi": rows}}})
        q = json.loads(r.content)
        a, b = q["startX"], q["endX"]
        legs.append((a, b))
        if a == 128:
            return httpx.Response(503)
        seconds = 600 if a == 127 or b == 127 else 120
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

    trips = run(handler, e.walking, e.Walk(minutes=19, lon=129, lat=37))
    assert len(legs) == 6 and (129, 127) in legs and (127, 129) in legs
    assert [t["minutes"] for t in trips] == [20, 4] and trips[0]["meters"] == 800
    assert trips[0]["outbound"] == ["129.0에서 127.0 방향으로 직진"]
    assert trips[0]["inbound"] == ["127.0에서 129.0 방향으로 직진"]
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
