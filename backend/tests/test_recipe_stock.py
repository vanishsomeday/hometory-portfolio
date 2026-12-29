import asyncio
from uuid import uuid4

import pytest

from app import chat, dialogue, harness, house_answers, recipe_stock
from app.bridge import bridge


def lot(name, quantity=1, days=1):
    return {"name": name, "quantity": quantity, "unit": "개", "days_left": days}


def sample(title, owned, missing):
    return harness.Recipe(
        title=title,
        minutes=20,
        available=[{"name": x, "amount": "1개"} for x in owned],
        extra=[{"name": x, "amount": "2개"} for x in missing],
        steps=["재료를 손질해요.", "냄비에 넣고 익혀요."],
    )


@pytest.mark.parametrize(
    "message",
    [
        "모츠나베 먹고싶은데 집 냉장고에 있는걸로 되나?",
        "모츠나베 레시피를 달라니까",
        "냉장고에 있는 재료로 모츠나베 만들 수 있을까요?",
    ],
)
def test_named_meal_uses_actual_stock(message, monkeypatch):
    calls = []

    async def read(ctx, name):
        calls.append(name)
        return {
            "stock": [
                lot("두부 300g"),
                lot("간장"),
                lot("양배추", 0),
                lot("부추", days=-1),
                lot("우유"),
                lot("장아찌"),
            ],
            "preferences": {},
            "spent": 0,
        }

    async def model(prompt, system, schema):
        assert schema is harness.RecipeMenu
        assert "소곱창" in prompt and "모츠나베" in prompt
        return schema(
            first=sample("모츠나베", ["우유", "장아찌"], []),
            second=sample("두부전골", ["양배추"], ["두부"]),
            more=None,
        ), {}

    monkeypatch.setattr(bridge, "call", read)
    monkeypatch.setattr(harness, "structured", model)
    body = harness.Input(
        request_id=uuid4(),
        message=message,
        history=[dict(question="냉장고에 뭐 있어?", answer="두부", kind="inventory")],
    )
    assert asyncio.run(house_answers.resolve(message, None)) is None
    assert not dialogue.direct_inventory(message)
    card = asyncio.run(chat.respond(body, None, asyncio.Queue(), {}))
    assert calls == ["get_inventory"]
    assert (
        card.type == "recipe"
        and "소곱창" in card.message
        and "어려워요" in card.message
    )
    first, second = card.data["options"]
    assert first["label"] == "모츠나베"
    recipe = first["recipe"]
    assert recipe["available"] == ["간장 1큰술", "두부 1/4모"]
    assert recipe["extra"] == [
        "소곱창 150g",
        "양배추 150g",
        "부추 한 줌",
        "마늘 2쪽",
        "다시마 육수 350ml",
    ]
    assert (
        "소곱창" in str(recipe["steps"])
        and "우유" not in str(recipe)
        and "장아찌" not in str(recipe)
    )
    assert second["recipe"]["available"] == ["두부 2개"]
    assert second["recipe"]["extra"] == ["양배추 1개"]


def test_no_duplicate_motsunabe_or_fake_inventory():
    stock = [
        lot(x)
        for x in ["소대창", "양배추", "부추", "마늘", "다시마육수", "진간장", "두부"]
    ]
    ref = recipe_stock.lookup("모츠나베", dict(stock=stock, preferences={}), {})
    menu = harness.RecipeMenu(
        first=sample("모츠나베", ["우유"], []),
        second=sample("두부 소면장국(모츠나베 스타일)", ["두부"], []),
        more=None,
    )
    card = recipe_stock.checked(menu, stock, "모츠나베", ref)
    assert "모두 있어요" in card.message
    assert card.data["recipe"]["extra"] == []
    assert "소대창 150g" in card.data["recipe"]["available"]
    assert "소대창" in str(card.data["recipe"]["steps"])
    assert recipe_stock.checked(menu, stock, "모츠나베", None).type == "chat"


def test_named_dish_guards_and_matching():
    assert dialogue.named_dish("김치찌개 냉장고 재료로 가능해?") == "김치찌개"
    for message in (
        "냉장고에 뭐 있지?",
        "냉장고 털기",
        "우유 기한 지났는데 먹어도 돼?",
        "소곱창 없이 모츠나베 레시피 알려줘",
        "모츠나베 말고 두부전골 레시피",
    ):
        assert not dialogue.named_dish(message)
    for profile in ({"냄비": "없음"}, {"두부": "기피"}, {"비건": "선호"}):
        assert (
            recipe_stock.lookup("모츠나베", dict(stock=[], preferences={}), profile)
            is None
        )
    assert (
        recipe_stock.lookup(
            "모츠나베", dict(stock=[], preferences={"avoid": "곱창"}), {}
        )
        is None
    )
    recipe = sample("계란국", ["무", "파", "간장"], ["계란"])
    result = recipe_stock.classify(
        recipe,
        recipe_stock.stock_names(
            [lot(n) for n in ("무청", "양파", "간장소스", "달걀")]
        ),
    )
    assert [i.name for i in result.available] == ["계란"]
    assert [i.name for i in result.extra] == ["무", "파", "간장"]
