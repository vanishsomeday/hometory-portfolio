"""Look up reusable ingredient thumbnails. Never send raw inventory to Wikimedia."""

import asyncio
import html
import re
import time
from urllib.parse import quote, urlsplit

import httpx
from fastapi import APIRouter, Depends
from pydantic import BaseModel, Field

from .session import current

router = APIRouter()
AGENT = "ChagokFood/1.0 (https://ai-team5-api.onrender.com)"
# Canonical public article titles. A slash separates equivalent Korean labels.
FOODS = """
즉석밥=Instant rice
우유/서울우유/흰우유/저지방우유/멸균우유/무지방우유/락토프리우유=Milk
두유=Soy milk
요거트/요구르트/플레인요거트=Yogurt
그릭요거트=Strained yogurt
치즈=Cheese
체다치즈=Cheddar cheese
모짜렐라/모짜렐라치즈=Mozzarella
버터/무염버터=Butter
생크림=Cream
아이스크림=Ice cream
양파/깐양파=Onion
적양파=Red onion
대파/쪽파/실파/파=Scallion
마늘/깐마늘/다진마늘=Garlic
당근=Carrot
감자/햇감자=Potato
고구마=Sweet potato
오이/백오이/다다기오이=Cucumber
토마토/완숙토마토=Tomato
방울토마토/대추방울토마토=Cherry tomato
파프리카/피망=Bell pepper
청양고추=Cheongyang chili pepper
고추/홍고추/풋고추=Chili pepper
배추/알배추=Napa cabbage
양배추=Cabbage
무/무우=Daikon
상추/청상추/적상추/양상추=Lettuce
깻잎=Perilla frutescens
부추=Allium tuberosum
시금치=Spinach
애호박=Aehobak
호박=Pumpkin
단호박=Kabocha
가지=Eggplant
브로콜리=Broccoli
옥수수=Maize
콩나물=Soybean sprout
숙주/숙주나물=Mung bean sprout
버섯/양송이/양송이버섯=Agaricus bisporus
표고/표고버섯=Shiitake
팽이버섯/팽이=Flammulina filiformis
느타리버섯/느타리=Oyster mushroom
새송이버섯/새송이=Pleurotus eryngii
생강=Ginger
아스파라거스=Asparagus
셀러리/샐러리=Celery
아보카도=Avocado
사과/부사=Fuji (apple)
배/신고배=Pyrus pyrifolia
바나나=Banana
귤/감귤=Mandarin orange
오렌지=Orange (fruit)
레몬=Lemon
라임=Lime (fruit)
딸기/냉동딸기=Strawberry
블루베리/냉동블루베리=Blueberry
포도/청포도=Grape
샤인머스캣=Shine Muscat
키위/참다래/골드키위=Kiwifruit
복숭아=Peach
망고=Mango
수박=Watermelon
멜론=Melon
참외=Korean melon
감/단감/홍시=Persimmon
파인애플=Pineapple
체리=Cherry
자두=Plum
소고기/쇠고기/한우=Beef
돼지고기/돼지앞다리살=Pork
삼겹살/대패삼겹살=Samgyeopsal
닭고기/생닭/닭가슴살/닭다리살=Chicken as food
소시지/소세지=Sausage
햄=Ham
베이컨=Bacon
새우/냉동새우/새우살=Shrimp and prawn as food
연어/생연어=Salmon as food
고등어=Mackerel as food
참치캔/참치통조림=Canned fish
어묵/오뎅=Fishcake
김/조미김=Gim (food)
미역=Wakame
쌀/백미=Rice
현미=Brown rice
콩/대두=Soybean
오트밀/귀리=Oatmeal
소면/국수/소면(미조리)=Sōmen
라면/봉지라면=Instant noodle
파스타/파스타면=Pasta
스파게티/스파게티면=Spaghetti
우동/우동면=Udon
떡/떡볶이떡/가래떡=Garaetteok
김치/배추김치=Kimchi
깍두기=Kkakdugi
만두/냉동만두=Mandu (food)
식빵/빵=White bread
베이글=Bagel
밀가루=Wheat flour
설탕/백설탕=Sugar
소금/천일염=Salt
고추장=Gochujang
된장=Doenjang
쌈장=Ssamjang
고춧가루=Gochugaru
참기름=Sesame oil
올리브유/올리브오일=Olive oil
식용유=Cooking oil
식초=Vinegar
케첩/케찹=Ketchup
마요네즈=Mayonnaise
후추/통후추=Black pepper
꿀/벌꿀=Honey
땅콩버터=Peanut butter
아몬드=Almond
호두=Walnut
초콜릿/초콜렛=Chocolate
커피/원두=Coffee
오렌지주스=Orange juice
"""
TITLES = {
    alias: title
    for line in FOODS.strip().splitlines()
    for aliases, title in [line.split("=")]
    for alias in aliases.split("/")
}
cache = {}
lock = asyncio.Lock()


def title_for(name):
    clean = "".join(name.split())
    clean = re.sub(
        r"(?:\d+(?:\.\d+)?(?:kg|ml|g|l|개|팩|봉|병|단))+$", "", clean, flags=re.I
    )
    return TITLES.get(clean)


async def query(client, host, titles, **params):
    response = await client.get(
        f"https://{host}/w/api.php",
        params={
            "action": "query",
            "format": "json",
            "formatversion": 2,
            "titles": "|".join(titles),
            **params,
        },
    )
    return response.raise_for_status().json()["query"]["pages"]


async def lookup(client, titles):
    pages = await query(
        client,
        "en.wikipedia.org",
        titles,
        prop="pageimages",
        piprop="name|thumbnail",
        pilicense="free",
        pithumbsize=500,
        pilimit=50,
    )
    files = {}
    for page in pages:
        name = page.get("pageimage", "").replace("_", " ")
        url = page.get("thumbnail", {}).get("source", "")
        parsed = urlsplit(url)
        if (
            parsed.scheme == "https"
            and parsed.netloc in {"thumb.wikimedia.org", "upload.wikimedia.org"}
            and parsed.path.startswith("/wikipedia/commons/")
            and name.lower().endswith((".jpg", ".jpeg", ".png", ".webp"))
        ):
            files.setdefault("File:" + name, []).append((page["title"], url))
    if not files:
        return {}
    credits = await query(
        client,
        "commons.wikimedia.org",
        list(files),
        prop="imageinfo",
        iiprop="extmetadata",
        iiextmetadatafilter="Artist|Attribution|LicenseShortName|LicenseUrl",
    )
    result = {}
    for file in credits:
        if not file.get("imageinfo"):
            continue
        meta = file["imageinfo"][0].get("extmetadata", {})
        license_name = meta.get("LicenseShortName", {}).get("value", "")
        if not re.fullmatch(r"CC BY(?:-SA)? [1-4]\.0|CC0|Public domain", license_name):
            continue
        raw = (meta.get("Attribution") or meta.get("Artist") or {}).get("value", "")
        author = " ".join(html.unescape(re.sub("<[^>]+>", "", raw)).split())
        if not author or len(author) > 240:
            continue
        source = "https://commons.wikimedia.org/wiki/" + quote(
            file["title"].replace(" ", "_"), safe=":"
        )
        for title, url in files.get(file["title"], []):
            result[title] = dict(
                url=url, source=source, credit=f"{author} · {license_name}"
            )
    return result


class PhotoRequest(BaseModel):
    names: list[str] = Field(min_length=1, max_length=50)


@router.post("/food/photos")
async def photos(body: PhotoRequest, ctx=Depends(current)):
    names = {name: title_for(name) for name in body.names if len(name) <= 80}
    titles = {title for title in names.values() if title}
    if not titles:
        return {}
    async with lock:
        now = time.monotonic()
        missing = sorted(t for t in titles if cache.get(t, (0, None))[0] <= now)
        if missing:
            try:
                async with httpx.AsyncClient(
                    headers={"User-Agent": AGENT}, timeout=5
                ) as client:
                    found = await lookup(client, missing)
            except (
                httpx.HTTPError,
                KeyError,
                TypeError,
                ValueError,
                IndexError,
                AttributeError,
            ):
                found = {}
            for title in missing:
                cache[title] = (
                    now + (86400 if title in found else 600),
                    found.get(title),
                )
        return {name: cache[t][1] for name, t in names.items() if t and cache[t][1]}
