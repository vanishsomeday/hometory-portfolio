import asyncio
import json
from uuid import uuid4

import pytest

from app import harness, options
from app.bridge import bridge
from app.chat import chat


def question(text):
    return harness.Input(message=text, request_id=uuid4())


def home(*ingredients):
    return {
        "stock": [{"name": n, "quantity": 1, "unit": "보유분"} for n in ingredients],
        "preferences": {},
        "spent": 0,
    }


def test_prompt_and_cook_show_actual_dishes(monkeypatch):
    pantry = home("두부", "계란", "즉석밥", "간장", "소면 (미조리)")

    async def inventory(ctx, name):
        assert name == "get_inventory"
        return pantry

    monkeypatch.setattr(bridge, "call", inventory)

    async def run():
        for body in (
            question("오늘 뭐 먹지?"),
            question("배고파"),
            harness.Input(action="cook", request_id=uuid4()),
        ):
            response = await chat(body, ctx=(uuid4(), None))
            text = "".join([s async for s in response.body_iterator])
            card = json.loads(text.split("event: component\ndata: ")[1].splitlines()[0])
            assert not card["actions"] and "recipe" not in card["data"]
            items = card["data"]["options"]
            assert len({x["label"] for x in items}) == len(items) == 4
            assert all(
                x["label"] == x["recipe"]["title"] and x["recipe"]["finish"]
                for x in items
            )
        pantry["stock"] = [
            x for x in pantry["stock"] if x["name"] not in ("즉석밥", "소면 (미조리)")
        ]
        pair = options.pantry(question("오늘 뭐 먹지?"), pantry)
        assert len(pair.data["options"]) == 2
        assert all("소면" not in x["recipe"]["available"] for x in pair.data["options"])
        pantry["preferences"]["avoid"] = "두부"
        assert options.pantry(question("오늘 뭐 먹지?"), pantry) is None

    asyncio.run(run())


@pytest.mark.parametrize(
    "text,mode",
    [
        ("오늘 뭐 먹지?", "cook"),
        ("두부 빼고 저녁 메뉴 추천", "cook"),
        ("배달로 뭐 시켜?", "delivery"),
        ("어떤 청소 도구를 살까?", "advice"),
        ("재고", None),
        ("안 배고파", None),
    ],
)
def test_question_intent(text, mode):
    body = question(text)
    assert options.route(body) == mode
    if text != "오늘 뭐 먹지?":
        assert options.pantry(body, home("두부", "계란", "간장", "소면")) is None


def test_alternatives(monkeypatch):
    async def generate(message, system, schema):
        assert "청소" in message
        return schema(
            question="어디부터 청소할까요?",
            first={"label": "주방", "detail": "싱크대 정리"},
            second={"label": "욕실", "detail": "타일 닦기"},
        ), {}

    monkeypatch.setattr(harness, "structured", generate)
    card, _ = asyncio.run(harness.alternatives("청소 어떻게 할까?", "advice"))
    assert [x["label"] for x in card.data["options"]] == ["주방", "욕실"]
