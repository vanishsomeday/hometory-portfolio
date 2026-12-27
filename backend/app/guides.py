"""Bounded Korean household retrieval. Only public, normalized concepts are cached."""

import json
import time
from collections import OrderedDict
from typing import Literal, get_args
from urllib.parse import urlparse

from fastapi import HTTPException

from .bridge import bridge
from .harness import Card

# Order matches the eight coordinates of home_ko_v1.
Topic = Literal["window", "air", "storage", "shelf", "egg", "raw", "board", "water"]
TAGS = (
    ["결로", "창문", "유리창", "단열", "물방울"],
    ["환기", "습도", "가습기", "온습도계"],
    ["냉장고", "냉장", "냉동", "보관", "밀폐", "장보기"],
    ["냉동실", "냉기", "문쪽", "안쪽", "온도변화"],
    ["달걀", "계란", "껍질", "뾰족", "계란판", "냉장실"],
    ["생고기", "생선", "육즙", "분리", "해산물"],
    ["도마", "교차오염", "조리도구", "세척", "칼"],
    ["누수", "곰팡이", "침수", "건조"],
)
HOSTS = {
    "www.kca.go.kr",
    "www.foodsafetykorea.go.kr",
    "www.foodsafety.gov",
    "www.epa.gov",
}
cache: OrderedDict = OrderedDict()


def query(topics):
    if not topics:
        return (), ()
    features = []
    for name in get_args(Topic):
        matched = name in topics
        features.append(int(matched))
    if any(features[3:7]):
        features[2] = 0.15 if any(features[4:7]) else 0.2
    terms = set()
    for weight, tags in zip(features, TAGS, strict=True):
        if weight == 1:
            terms.update(tags)
    return tuple(sorted(terms)[:16]), tuple(features)


async def retrieve(ctx, query):
    terms, features = query
    if not features:
        return []
    now = time.monotonic()
    entry = cache.get(query)
    if entry and entry[0] > now:
        cache.move_to_end(query)
        return entry[1]
    result = await bridge.call(
        ctx, "search_guides", terms=list(terms), features=list(features)
    )
    sources = result["sources"][:2]
    for source in sources:
        url = urlparse(source["url"])
        if url.scheme != "https" or url.hostname not in HOSTS or not source["excerpt"]:
            raise HTTPException(503, "invalid_source")
    if sources:
        cache[query] = (now + 300, sources)
        if len(cache) > 128:
            cache.popitem(last=False)
    return sources


def guide_card(sources):
    if not sources:
        return Card(
            type="guide",
            state="needs_input",
            message="확인한 자료만으로는 판단하기 어려워요. 식품의 포장 표시나 문제가 생긴 장소와 상태를 조금 더 알려 주세요.",
        )
    return Card(
        type="guide",
        message="\n\n".join(x["excerpt"] for x in sources),
        sources=sources,
    )


def grounded(message, sources):
    return json.dumps(
        {"question": message, "evidence": [s["excerpt"] for s in sources]},
        ensure_ascii=False,
    )
