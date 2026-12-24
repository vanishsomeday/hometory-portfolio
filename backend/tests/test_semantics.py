"""Opt in to one real structured GPT decision per selected case."""

import asyncio
import os
from uuid import uuid4

import pytest

from app import dialogue, harness

pytestmark = pytest.mark.skipif(
    os.getenv("TEAM5_LIVE_ROUTING") != "1", reason="requires explicit GPT budget"
)
CASES = [
    ("오늘 뭐 먹지?", None, "meal_selection", None),
    ("배고파", None, "meal_selection", None),
    ("두부로 뭐 해먹을까?", None, "cook", None),
    ("두부로 뭐 해 먹을까?", "delivery", "cook", None),
    ("배고픈데 계란으로 만들 만한 거 있어?", None, "cook", None),
    ("두부 요리 시킬까?", None, "delivery", None),
    ("저메추", None, "meal_selection", None),
    ("냉장고 보관법 알려줘", None, "search_guides", None),
    ("배달로 먹기", None, "delivery", None),
    ("집에서 요리", None, "cook", None),
    ("재고로 메뉴 4개 추천해줘", None, "cook", None),
    ("배고픈데 배달 뭐 시켜?", None, "delivery", None),
    ("냉장고에 뭐 있어?", None, "get_inventory", None),
    ("두부 먹어도 돼?", None, "none", None),
    ("두부 빼고 저녁 메뉴 추천", None, "cook", None),
    ("배달로 뭐 시켜?", None, "delivery", None),
    ("어떤 청소 도구를 살까?", None, "none", None),
    ("재고", None, "get_inventory", None),
    ("안 배고파", None, "none", None),
    ("배달 시킬까", "delivery", "delivery", None),
    ("면요리 먹고 싶어", "delivery", "delivery", None),
    ("배달 면요리 먹고 싶다고", "delivery", "delivery", None),
    ("국물 있는 걸로", "delivery", "delivery", None),
    ("배달 말고 집에서 요리", "delivery", "cook", None),
    ("1번으로 어떻게 주문해?", "delivery", "none", None),
    ("산책 루트 추천해줄래?", "delivery", "prepare_walk", None),
    ("청소 어떻게 할까?", "delivery", "none", None),
    ("배달 안 시킬래", None, "none", None),
    ("배달은 됐어", None, "none", None),
    ("배달 시키지 말고 집에서 해먹자", None, "cook", None),
    ("내일 저녁 7시에 뭐하지?", None, "none", None),
    ("산책로 주변 맛집 추천해줘", None, "none", None),
    ("산책 루트 추천해줘. 날씨는 상관없어", None, "prepare_walk", None),
    ("너 이름이 뭐야?", None, "none", None),
    ("공부 방법 추천해줘", None, "none", None),
    ("쿠폰을 적용시키려면?", None, "none", None),
    ("배달 시켜 먹자", None, "delivery", None),
    ("영화 추천해줘", None, "none", None),
    ("청소 도구 추천", None, "none", None),
    ("이번 주 식비 얼마나 썼어?", "budget", "get_budget", None),
    ("그럼 얼마 남았어?", "budget", "get_budget", None),
    ("식비 잔액 알려줘", "budget", "get_budget", None),
    ("냉장고에 남은 재료 알려줘", "budget", "get_inventory", None),
    ("냉장고에 뭐 있지?", "budget", "get_inventory", None),
    ("재고 보여줘", "budget", "get_inventory", None),
    ("서울역에서 한 시간 반 산책 코스 추천해 줘", "walk", "prepare_walk", 90),
    ("두 시간 10분 걷기 코스", "walk", "prepare_walk", 130),
    ("그럼 20분만 걸을래", "walk", "prepare_walk", 20),
    ("15분으로 바꿔줘", "walk", "prepare_walk", 15),
    ("그럼 20분만 요리할래", "walk", "cook", None),
]


@pytest.mark.parametrize("text,prior,tool,minutes", CASES)
def test_live_decision(text, prior, tool, minutes):
    history = (
        [
            dict(
                kind=prior,
                question={
                    "walk": "산책",
                    "delivery": "배달 추천",
                    "budget": "이번 주 식비",
                }[prior],
                answer="선택",
                minutes=45 if prior == "walk" else None,
                choices=["우동", "피자"] if prior == "delivery" else [],
            )
        ]
        if prior
        else []
    )
    body = harness.Input(message=text, request_id=uuid4(), history=history)
    action, _ = asyncio.run(dialogue.decide(body))
    assert action.tool == tool
    if minutes:
        assert action.minutes == minutes
