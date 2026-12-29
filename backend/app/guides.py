"""Bounded Korean household retrieval. Only public, normalized concepts are cached."""

import json
import re
import time
from collections import OrderedDict
from typing import Literal, get_args
from urllib.parse import urlparse

from fastapi import HTTPException

from .bridge import bridge
from .guide_index import documents, features, library, rank
from .harness import Card

# Order matches the eight coordinates of home_ko_v1.
Topic = Literal["window", "air", "storage", "shelf", "egg", "raw", "board", "water"]
# Corpus-only topics have no coordinate in the deployed database.
GuideTopic = Literal[Topic, "laundry", "defrost", "moving", "housing"]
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
    "aggie-horticulture.tamu.edu",
    "www.kca.go.kr",
    "www.foodsafetykorea.go.kr",
    "www.foodsafety.gov",
    "www.epa.gov",
    "www.lg.com",
    "ask.fsis.usda.gov",
    "www.easylaw.go.kr",
    "www.myhome.go.kr",
}
cache: OrderedDict = OrderedDict()


def query(topics):
    if not set(topics).intersection(get_args(Topic)):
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
        if (
            url.scheme != "https"
            or url.hostname not in HOSTS
            or url.username is not None
            or not source["excerpt"].strip()
        ):
            raise HTTPException(503, "invalid_source")
    if sources:
        cache[query] = (now + 300, sources)
        if len(cache) > 128:
            cache.popitem(last=False)
    return sources


async def evidence(ctx, topics, question, usage):
    if not topics:
        return []
    groups = {}
    for topic in dict.fromkeys(topics):
        groups[topic] = await retrieve(ctx, query([topic]))
    return await rank(question, groups, usage)


def recovery_topics(question):
    """Only recover a failed plan when independent index terms agree."""
    tokens = features(question or "")
    scores = [sum(tag in tokens for tag in tags) for tags in TAGS]
    peak = max(scores)
    if peak < 2 or scores.count(peak) != 1:
        return []
    return [get_args(Topic)[scores.index(peak)]]


def guidance_fields(source):
    if any(row == source for _, _, row in library()):
        return next(
            (
                doc["clarify"]
                for doc in documents()
                if doc["url"] == source["url"] and "clarify" in doc
            ),
            None,
        )
    return None


def guide_card(sources):
    if not sources:
        return Card(
            type="guide",
            state="needs_input",
            message="확인한 자료만으로는 판단하기 어려워요. 식품의 포장 표시나 문제가 생긴 장소와 상태를 조금 더 알려 주세요.",
        )
    lines = [f"[{i}] {x['excerpt']}" for i, x in enumerate(sources, 1)]
    fields = dict.fromkeys(
        field for source in sources for field in (guidance_fields(source) or [])
    )
    if fields:
        lines.append(
            "조금 더 정확히 안내해 드릴 수 있도록 다음 정보를 알려 주실래요? "
            + " · ".join(fields)
        )
    return Card(
        type="guide",
        message="\n\n".join(lines),
        sources=sources,
    )


def grounded(message, sources, profile=None):
    return json.dumps(
        {
            "question": message,
            "profile": profile or {},
            "evidence": [s["excerpt"] for s in sources],
        },
        ensure_ascii=False,
    )


def checked_answer(text, sources):
    """Citations and numeric claims are checked before display, not after streaming."""
    if text.strip() == "UNKNOWN" or not sources:
        return guide_card([])
    seen = set()
    for line in text.strip().splitlines():
        if not line.strip():
            continue
        match = re.fullmatch(r"\[([1-9])\]\s+([^\[\]]+)", line.strip())
        if not match or "://" in line or "www." in line:
            return guide_card(sources)
        index = int(match[1]) - 1
        if index >= len(sources):
            return guide_card(sources)
        if len(sources) > 1:
            words = features(match[2])
            overlaps = [sum((words & features(s["excerpt"])).values()) for s in sources]
            if not overlaps[index] or overlaps[index] < max(overlaps):
                return guide_card(sources)
        numbers = r"\d+(?:[.]\d+)?(?:시간|분|초|일|회|도|%|℃|°C)?"
        if set(re.findall(numbers, match[2])) - set(
            re.findall(numbers, sources[index]["excerpt"])
        ):
            return guide_card(sources)
        seen.add(index)
    if len(seen) != len(sources):
        return guide_card(sources)
    return Card(type="guide", message=text.strip(), sources=sources)
