"""Bounded Korean household retrieval. Only public, normalized concepts are cached."""

import json
import time
from collections import OrderedDict
from urllib.parse import urlparse

from fastapi import HTTPException

from .bridge import bridge
from .harness import Card

# Keyword tags and paraphrases share the eight coordinates of home_ko_v1.
TOPICS = (
    ("결로 창문 유리창 단열 물방울", "창틀 창가 창유리 성에 김서 김이서 이슬 물이맺"),
    ("환기 습도 가습기 온습도계", "공기순환 습기 습해 습한 눅눅"),
    ("냉장고 냉장 냉동 보관 밀폐 장보기", "냉장보관 갈무리 식품저장 식재료정리"),
    ("냉동실 냉기 문쪽 안쪽 온도변화", "냉동칸 문칸 꽉채"),
    ("달걀 계란 껍질 뾰족 계란판 냉장실", "달걀판 알보관 에그"),
    ("생고기 생선 육즙 분리 해산물", "날고기 날생선 정육 핏물"),
    ("도마 교차오염 조리도구 세척 칼", "같은칼 칼씻 주방위생 식칼"),
    ("누수 곰팡이 침수 건조", "물샘 물이새 젖은벽 젖은가구 물이샌"),
)
HOSTS = {
    "www.kca.go.kr",
    "www.foodsafetykorea.go.kr",
    "www.foodsafety.gov",
    "www.epa.gov",
}
cache: OrderedDict = OrderedDict()


def plan(message: str):
    text = "".join(message.split()).rstrip("?.!")
    if not text:
        return None
    household = any(
        x in text
        for x in (
            "결로",
            "습도",
            "물방울",
            "환기",
            "곰팡이",
            "누수",
            "침수",
            "가습기",
            "창틀",
            "창가",
            "이슬",
            "성에",
            "김서",
            "김이서",
            "습기",
            "물이맺",
            "눅눅",
            "물이새",
            "젖은벽",
            "젖은가구",
            "온습도계",
        )
    )
    food = any(
        x in text
        for x in (
            "보관",
            "교차오염",
            "세척",
            "위생",
            "해동",
            "밀폐",
            "소비기한",
            "유통기한",
            "저장법",
            "어디에둬",
            "어디다둬",
            "냉동칸",
            "도마",
            "칼씻",
            "식중독",
            "냉장고정리",
        )
    )
    if not household and not food:
        return None
    # Do not claim shelf life or a diagnosis from general storage/ventilation notes.
    if any(
        x in text
        for x in (
            "몇일",
            "며칠",
            "얼마나오래",
            "먹어도",
            "소비기한",
            "유통기한",
            "해동",
            "중독",
            "진단",
            "제거제",
            "곰팡이제거",
            "락스",
        )
    ):
        return (), ()
    terms = []
    features = []
    for tags, synonyms in TOPICS:
        matches = [tag for tag in tags.split() if tag in text]
        terms.extend(matches)
        features.append(
            float(bool(matches) or any(s in text for s in synonyms.split()))
        )
    if (
        not household
        and not any(features[3:])
        and not any(
            w in text
            for w in ("냉장", "냉동", "식품", "음식", "식재료", "밀폐", "장보기")
        )
    ):
        return (), ()
    if features[3] and not any(features[4:7]):
        features[2] = 0.2
        terms = [t for t in terms if t not in TOPICS[2][0].split()]
    if any(features[4:7]):
        features[2] = 0.15
        terms = [t for t in terms if t not in TOPICS[2][0].split()]
    if household and not any(features):
        return (), ()
    return tuple(sorted(set(terms))[:16]), tuple(features)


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


def quick_lookup(message):
    # Short topic lookups reuse reviewed passages verbatim. Questions needing
    # explanation get a grounded model response with the same sources.
    text = "".join(message.split())
    return len(text) <= 12 and text.endswith(
        (
            "보관법",
            "예방법",
            "정리법",
            "관리법",
            "세척법",
            "예방",
            "보관",
            "결로",
            "맺혀",
            "환기",
            "습도",
        )
    )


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
