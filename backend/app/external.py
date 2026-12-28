"""Read-only provider adapters. No personal data in the shared result cache."""

import asyncio
import json
import logging
import math
import os
import re
import secrets
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from statistics import median
from urllib.parse import quote

import httpx
from pydantic import BaseModel, Field

MONTHLY = json.loads(
    Path(__file__).with_name("monthly.json").read_text(encoding="utf-8")
)
KEYS = ("DATA_GO_KR_KEY", "FOODSAFETY_KEY", "TMAP_KEY")
KST = timezone(timedelta(hours=9))
REGIONS = {
    "서울": "1101",
    "부산": "2100",
    "대구": "2200",
    "인천": "2300",
    "광주": "2401",
    "대전": "2501",
    "울산": "2601",
    "수원": "3111",
    "강릉": "3214",
    "춘천": "3211",
    "청주": "3311",
    "전주": "3511",
    "포항": "3711",
    "제주": "3911",
    "의정부": "3113",
    "순천": "3613",
    "안동": "3714",
    "창원": "3814",
    "용인": "3145",
    "세종": "2701",
    "성남": "3112",
    "고양": "3138",
    "천안": "3411",
    "김해": "3818",
}
cache = {}


class Price(BaseModel):
    day: date
    region: str = Field(max_length=10)
    category: int | None = Field(default=None, ge=100, le=600, multiple_of=100)
    name: str = Field(min_length=1, max_length=60)
    variety: str = Field(default="", max_length=50)
    grade: str = Field(default="", max_length=10)
    grams: float = Field(gt=0, le=1000000)
    amount: int = Field(gt=0, le=999999999)


class Waypoint(BaseModel):
    lat: float = Field(ge=33, le=39)
    lon: float = Field(ge=124, le=132)


class Walk(BaseModel):
    heading: int | None = Field(default=None, ge=0, le=7)
    waypoint: Waypoint | None = None
    minutes: int = Field(ge=5, le=240)
    origin: str = Field(default="", max_length=100)
    lat: float | None = Field(default=None, ge=33, le=39)
    lon: float | None = Field(default=None, ge=124, le=132)


async def public(key, loader):
    if key not in cache:
        data = await loader()
        if data:
            if len(cache) >= 64:
                cache.pop(next(iter(cache)))
            cache[key] = data
        return data
    return cache[key]


async def recipes(client, key, ingredient):
    ingredient = ingredient.replace(" ", "")
    if not re.fullmatch("[가-힣]{1,15}", ingredient):
        return []
    url = f"https://openapi.foodsafetykorea.go.kr/api/{quote(key, safe='')}/COOKRCP01/json/1/5/RCP_PARTS_DTLS={quote(ingredient)}"
    rows = (await client.get(url)).raise_for_status().json()["COOKRCP01"]
    if rows.get("RESULT", {}).get("CODE") == "INFO-200":
        return []
    return [
        {
            "name": r["RCP_NM"][:60],
            "parts": r["RCP_PARTS_DTLS"][:240],
            "method": r["RCP_WAY2"][:30],
        }
        for r in rows["row"]
        if ingredient in r["RCP_PARTS_DTLS"].replace(" ", "")
    ][:3]


def unpack(r):
    r.raise_for_status()
    if r.status_code == 204:
        return [], 0
    body = r.json()
    body = body.get("response", body)
    header = body.get("header", {})
    if str(header.get("resultCode", "")) in {"03", "204"}:
        return [], 0
    if str(header.get("resultCode", "")) not in {
        "0",
        "00",
        "000",
        "0000",
        "000000",
        "00000000",
        "200",
        "NORMAL_SERVICE",
    }:
        raise ValueError
    body = body["body"]
    rows = body.get("items") or []
    if isinstance(rows, dict):
        rows = rows.get("item") or []
    if isinstance(rows, dict):
        rows = [rows]
    return rows, int(body.get("totalCount", len(rows)))


async def seasonal(client, key, today):
    month = today.strftime("%m")
    candidates = MONTHLY["months"][month]
    r = await client.get(
        "https://apis.data.go.kr/1390803/allbaroFoodMonth/foodList",
        params={
            "serviceKey": key,
            "format": "json",
            "srchMonth": month,
            "srchFdmtNm": candidates[0],
        },
    )
    rows, _ = unpack(r)
    confirmed = [x["fdmtNm"] for x in rows if x.get("fdmtNm") in candidates]
    if not confirmed:
        raise ValueError
    return {
        "status": "ok",
        "items": list(dict.fromkeys(confirmed + candidates)),
        "day": today.isoformat(),
        "confirmed": confirmed,
        "as_of": MONTHLY["as_of"],
    }


def prices(rows, p, day):
    markets = {}
    for row in rows:
        if tuple(
            str(row.get(k, "")).strip() for k in ("item_nm", "vrty_nm", "grd_nm")
        ) != (p.name, p.variety, p.grade):
            continue
        if str(row["exmn_ymd"]).replace("-", "") != day.strftime("%Y%m%d"):
            continue
        if str(row["sgg_cd"]) != REGIONS[p.region]:
            continue
        unit = str(row["unit"]).strip().lower()
        if not re.fullmatch(r"(?:[0-9.,]+\s*)?(kg|g|그램|킬로그램)", unit):
            continue
        market = row.get("mrkt_cd")
        value = str(row.get("exmn_dd_cnvs_prc", "")).replace(",", "")
        if market and re.fullmatch(r"\d+(?:\.\d+)?", value) and float(value) > 0:
            markets.setdefault(market, []).append(float(value))
    return [median(v) for v in markets.values()]


async def retail(client, key, p, today):
    if p.day > today or p.region not in REGIONS:
        return []

    async def fetch():
        params = {
            "serviceKey": key,
            "numOfRows": 1000,
            "returnType": "JSON",
            "cond[exmn_ymd::LTE]": p.day.strftime("%Y%m%d"),
            "cond[exmn_ymd::GTE]": (p.day - timedelta(days=7)).strftime("%Y%m%d"),
            "cond[sgg_cd::EQ]": REGIONS[p.region],
        }
        if p.category is not None:
            params["cond[ctgry_cd::EQ]"] = p.category
        rows = []
        for page in range(1, 21):
            r = await client.get(
                "https://apis.data.go.kr/B552845/periodRetail/price",
                params={**params, "pageNo": page},
            )
            batch, total = unpack(r)
            rows.extend(batch)
            if len(rows) >= total:
                return rows
            if not batch:
                break
        raise ValueError("incomplete price data")

    rows = await public((today, p.day, p.region, p.category), fetch)
    if not p.variety or not p.grade:
        # Keep each observed variety and grade separate. Never blend grades.
        options = {}
        for row in rows:
            name, variety, grade = (
                str(row.get(k) or "").strip() for k in ("item_nm", "vrty_nm", "grd_nm")
            )
            if not variety or not grade or name != p.name.strip():
                continue
            options.setdefault((variety, grade), []).append(row)
        quotes = []
        for (variety, grade), subset in sorted(options.items()):
            exact = p.model_copy(
                update={"name": p.name.strip(), "variety": variety, "grade": grade}
            )
            if match := latest_quote(subset, exact):
                quotes.append(dict(**match[0], variety=variety, grade=grade))
        return quotes
    return latest_quote(rows, p)


def latest_quote(rows, p):
    for offset in range(8):
        day = p.day - timedelta(days=offset)
        vals = prices(rows, p, day)
        if vals:
            ref = median(vals)
            paid = p.amount * 1000 / p.grams
            return [
                dict(
                    day=day.isoformat(),
                    reference=round(ref),
                    paid=round(paid),
                    difference=round(p.amount - ref * p.grams / 1000),
                    percent=round((paid / ref - 1) * 100, 1),
                )
            ]
    return []


TMAP = "https://apis.openapi.sk.com/tmap/"


async def walking(client, key, p):
    headers = {"appKey": key}

    async def search(term, **params):
        r = await client.get(
            TMAP + "pois",
            headers=headers,
            params=dict(
                version=1,
                searchKeyword=term,
                reqCoordType="WGS84GEO",
                resCoordType="WGS84GEO",
                **params,
            ),
        )
        return r.raise_for_status().json()["searchPoiInfo"]["pois"]["poi"]

    def point(row):
        return (
            float(row.get("frontLon") or row["noorLon"]),
            float(row.get("frontLat") or row["noorLat"]),
        )

    if p.origin.strip():
        found = await search(p.origin.strip(), count=1)
        if not found:
            return []
        start = point(found[0])
        name = found[0]["name"]
    else:
        start = (p.lon, p.lat)
        name = "현재 위치"

    async def leg(a, b):
        r = await client.post(
            TMAP + "routes/pedestrian",
            params={"version": 1},
            headers=headers,
            json=dict(
                startX=a[0],
                startY=a[1],
                endX=b[0],
                endY=b[1],
                startName="A",
                endName="B",
                reqCoordType="WGS84GEO",
                resCoordType="WGS84GEO",
            ),
        )
        features = r.raise_for_status().json()["features"]
        prop = features[0]["properties"]
        directions = []
        turn = b
        lines = []
        road = ""
        for f in features:
            if f.get("geometry", {}).get("type") == "LineString":
                street = f.get("properties", {}).get("name")
                if (
                    street
                    and isinstance(street, str)
                    and street.strip() not in ("A", "B", "도로명없음")
                ):
                    road = street.strip()[:50]
                coords = f["geometry"].get("coordinates")
                if not coords or len(coords) < 2:
                    raise ValueError
                # Keep separate street segments so the map cannot invent shortcuts.
                line = []
                for point_xy in coords:
                    x, y = float(point_xy[0]), float(point_xy[1])
                    if not (124 <= x <= 132 and 33 <= y <= 39):
                        raise ValueError
                    line.append((x, y))
                lines.append(line)
                turn = line[-1]
                continue
            sentence = str(f.get("properties", {}).get("description") or "").strip()
            if sentence and (not directions or sentence != directions[-1]):
                directions.append(sentence[:300])
        seconds, meters = int(prop["totalTime"]), int(prop["totalDistance"])
        if min(seconds, meters) <= 0:
            raise ValueError
        return seconds, meters, directions, turn, road, lines

    limit = p.minutes * 60
    scale = math.cos(math.radians(start[1]))

    async def route(label, end):
        out, back = await asyncio.gather(leg(start, end), leg(end, start))
        seconds = out[0] + back[0]
        return dict(
            origin=name,
            name=label + (" · " + out[4] if out[4] else ""),
            turnLon=out[3][0],
            turnLat=out[3][1],
            seconds=seconds,
            minutes=math.ceil(seconds / 60),
            meters=out[1] + back[1],
            outLines=out[5],
            backLines=back[5],
            outbound=out[2],
            inbound=back[2],
            outMeters=out[1],
            backMeters=back[1],
        )

    if p.waypoint:
        return [await route("직접 선택한 반환점", (p.waypoint.lon, p.waypoint.lat))]

    compass = ("북쪽", "북동쪽", "동쪽", "남동쪽", "남쪽", "남서쪽", "서쪽", "북서쪽")
    heading = p.heading if p.heading is not None else secrets.randbelow(8)

    async def probe(direction, radius):
        angle = direction * math.pi / 4
        end = (
            start[0] + radius * math.sin(angle) / (111000 * scale),
            start[1] + radius * math.cos(angle) / 111000,
        )
        return await route(compass[direction] + " 방면", end)

    radius = p.minutes * 26
    probes = [heading, (heading + 2) % 8]
    first = await asyncio.gather(
        *(probe(d, radius) for d in probes), return_exceptions=True
    )

    def fits(r):
        return 0.8 * limit <= r["seconds"] <= limit

    measured = [
        (d, r) for d, r in zip(probes, first, strict=True) if isinstance(r, dict)
    ]
    valid = [r for _, r in measured if fits(r)]
    if len(valid) < 2:
        misses = [(d, r) for d, r in measured if not fits(r)]
        direction = (heading + 5) % 8
        if misses:
            direction, miss = min(
                misses, key=lambda pair: abs(pair[1]["seconds"] - limit)
            )
            radius *= 0.91 * limit / miss["seconds"]
            radius = min(radius, p.minutes * 40)
        try:
            last = await probe(direction, radius)
        except (httpx.HTTPError, ValueError, KeyError, TypeError, IndexError):
            if not measured:
                raise
        else:
            if fits(last):
                valid.append(last)
    return sorted(valid, key=lambda r: -r["seconds"])


async def lookup(kind, params):
    # httpx info logs contain request URLs, including query credentials.
    logging.getLogger("httpx").setLevel(logging.WARNING)
    today = datetime.now(KST).date()
    key = os.getenv(
        "DATA_GO_KR_KEY" if kind in ("KAMIS", "NONGSARO") else kind + "_KEY"
    )
    if not key:
        return {"status": "unconfigured", "items": []}
    try:
        async with (
            asyncio.timeout(5 if kind == "FOODSAFETY" else 15),
            httpx.AsyncClient(timeout=4) as client,
        ):
            if kind == "FOODSAFETY":
                items = await recipes(client, key, params["ingredient"])
            elif kind == "KAMIS":
                items = await retail(client, key, Price(**params), today)
            elif kind == "NONGSARO":
                return await public(
                    today.strftime("%Y-%m"), lambda: seasonal(client, key, today)
                )
            else:
                items = await walking(client, key, Walk(**params))
        return {
            "status": "ok" if items else "empty",
            "items": items,
            "day": today.isoformat(),
        }
    except (
        httpx.HTTPError,
        TimeoutError,
        ValueError,
        KeyError,
        IndexError,
        TypeError,
        AttributeError,
    ):
        if kind == "NONGSARO":
            return {
                "status": "snapshot",
                "items": MONTHLY["months"][today.strftime("%m")],
                "as_of": MONTHLY["as_of"],
                "confirmed": [],
            }
        return {"status": "unavailable", "items": []}
