"""Look up reusable ingredient thumbnails. Never send raw inventory to Wikimedia."""

import asyncio
import html
import re
import time
from pathlib import Path
from urllib.parse import quote, urlsplit

import httpx
from fastapi import APIRouter, Depends
from pydantic import BaseModel, Field

from .session import current

router = APIRouter()
AGENT = "ChagokFood/1.0 (https://ai-team5-api.onrender.com)"
# Allowlisted article or file titles. Never forward an unrecognized user label.
FOODS = Path(__file__).with_name("ingredient_photos.txt").read_text(encoding="utf8")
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
    articles = [title for title in titles if not title.startswith("File:")]
    pages = (
        await query(
            client,
            "en.wikipedia.org",
            articles,
            prop="pageimages",
            piprop="name|thumbnail",
            pilicense="free",
            pithumbsize=500,
            pilimit=50,
        )
        if articles
        else []
    )
    files = {t: [(t, None)] for t in titles if t.startswith("File:")}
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
        iiprop="extmetadata|url",
        iiurlwidth=500,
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
            if not url:
                url = file["imageinfo"][0].get("thumburl", "")
                parsed = urlsplit(url)
                if (
                    parsed.scheme != "https"
                    or parsed.netloc
                    not in {"thumb.wikimedia.org", "upload.wikimedia.org"}
                    or not parsed.path.startswith("/wikipedia/commons/")
                ):
                    continue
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
