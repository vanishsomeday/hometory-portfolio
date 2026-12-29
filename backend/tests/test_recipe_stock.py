import asyncio
import json
from uuid import uuid4

import pytest

from app import chat, dialogue, harness, house_answers, recipe_stock
from app.bridge import bridge


def lot(name, quantity=1, days=1):
    return {"name": name, "quantity": quantity, "unit": "개", "days_left": days}


def test_menu_excludes_unrequested_variation_and_only_matches_recipe_items():
    def dish(title, names, variation=False):
        return dict(
            title=title,
            common_name=None,
            minutes=15,
            unrequested_variation=variation,
            ingredients=[dict(name=n, amount="1인분") for n in names],
            steps=["재료를 준비해요.", " · ".join(names) + " 순서로 조리해요."],
        )

    stock = [lot("우유"), lot("계란"), lot("된장"), lot("두부", days=-1)]
    basic = dish("두부된장찌개", ["된장", "두부", "대파"])
    unexpected = dish("된장찌개", ["된장", "우유", "계란"], True)
    requested = dish("우유 계란찜", ["우유", "계란"])
    menu = harness.RecipeMenu(
        first=unexpected,
        second=basic,
        more=dict(first=requested, second=dish("감자국", ["감자"])),
    )
    options = menu.as_card(stock).data["options"]
    assert [x["label"] for x in options] == ["두부된장찌개", "우유 계란찜"]
    assert options[0]["recipe"]["available"] == ["된장 1인분"]
    assert options[0]["recipe"]["extra"] == ["두부 1인분", "대파 1인분"]
    assert options[1]["recipe"]["available"] == ["우유 1인분", "계란 1인분"]
    assert menu.as_card([]).data["options"][0]["recipe"]["available"] == []
    assert (
        harness.RecipeMenu(first=unexpected, second=basic, more=None)
        .as_card(stock)
        .state
        == "needs_input"
    )


def sample(title, owned, missing):
    return harness.Recipe(
        title=title,
        minutes=20,
        available=[{"name": x, "amount": "1개"} for x in owned],
        extra=[{"name": x, "amount": "2개"} for x in missing],
        steps=["재료를 손질해요.", "냄비에 넣고 익혀요."],
    )


def proposal(recipe):
    return harness.MenuRecipe(
        title=recipe.title,
        minutes=recipe.minutes,
        ingredients=recipe.available + recipe.extra,
        steps=recipe.steps,
        unrequested_variation=False,
    )


def test_recommended_names_survive_selection_and_keep_stock_classification():
    def suggestion(title, name, core):
        draft = proposal(sample(title, [core], ["계란", "밥"]))
        return dict(**draft.model_dump(), common_name=name)

    first = suggestion("소고기 계란덮밥", "타닌동", "소고기")
    second = suggestion("닭고기 계란덮밥", "오야코동", "닭고기")
    menu = harness.RecipeMenu(first=first, second=second, more=None)
    card = menu.as_card([lot("계란")])
    options = card.data["options"]
    labels = [o["label"] for o in options]
    assert labels == ["타닌동(소고기 계란덮밥)", "오야코동(닭고기 계란덮밥)"]
    assert [o["recipe"]["title"] for o in options] == labels
    assert options[0]["recipe"]["available"] == ["계란 2개"]
    assert options[0]["recipe"]["extra"] == ["소고기 1개", "밥 2개"]
    turn = harness.PriorTurn(
        question="메뉴 추천",
        answer=card.message,
        kind="recipe",
        choices=labels,
        selected=labels[0] + " · 계란 2개",
    )
    assert dialogue.selected_title(turn) == labels[0]
    assert (
        "common_name"
        not in recipe_stock.DishResult.model_json_schema()["$defs"]["MenuRecipe"][
            "properties"
        ]
    )
    with pytest.raises(harness.ProviderError):
        harness.RecipeMenu(
            first=first, second=second | {"title": "소고기계란덮밥"}, more=None
        ).as_card([])


@pytest.mark.parametrize(
    "name", [None, "  ", "123", " 계란 밥 ", "별칭(설명)", "이\n름", "가" * 46]
)
def test_unusable_common_name_keeps_plain_title(name):
    draft = proposal(sample("계란밥", ["밥"], ["계란"]))
    item = harness.RecommendedRecipe(**draft.model_dump(), common_name=name)
    assert item.display_title(item.title) == "계란밥"


@pytest.mark.parametrize(
    "message,title,core,side",
    [
        (
            "모츠나베 먹고싶은데 집 냉장고에 있는걸로 되나?",
            "모츠나베",
            "소곱창",
            "두부",
        ),
        ("모츠나베 레시피를 달라니까", "모츠나베", "소대창", "부추"),
        ("두부조림 2인분 레시피 알려줘", "두부조림", "두부", "간장"),
        ("집에 있는 걸로 김치찌개 끓일 수 있어?", "김치찌개", "김치", "두부"),
        ("Carbonara 만들려면 뭘 더 사야 돼?", "Carbonara", "파스타", "달걀"),
        ("새우 볶음밥 두 명 먹을 건데 뭐가 모자라?", "새우 볶음밥", "새우", "밥"),
        ("냉장고에 있는 재료로 감자전 가능해?", "감자전", "감자", "소금"),
    ],
)
def test_named_meal_uses_actual_stock(message, title, core, side, monkeypatch):
    calls = []
    monkeypatch.setenv("FOODSAFETY_KEY", "fixture")

    async def read(ctx, name, **args):
        calls.append(name)
        if name == "find_recipes":
            assert args == {"params": {"dish": title}}
            return {"items": [{"name": title, "parts": core, "method": "참고 자료"}]}
        return {
            "stock": [
                lot(side + " 300g"),
                lot(core, 0),
                lot(core, days=-1),
                lot("남은반찬"),
            ],
            "preferences": {},
            "spent": 0,
        }

    async def model(prompt, system, schema):
        calls.append(schema.__name__)
        assert "남은반찬" not in prompt
        if schema is dialogue.Decision:
            assert "dish.core" in system
            return schema(
                request=message,
                dish={"name": title, "core": [core]},
                cooking_quote="",
                method_change_quote="",
                inventory_items=[],
                changes=[],
                ledger=None,
                tool="get_inventory",
                facts=[],
                answer="",
                related_turns=[],
                exclude_previous=False,
                use_recipe_sources=False,
                total_minutes=None,
                interval_minutes=None,
                topics=[],
                explain=False,
                choices=None,
            ), {"prompt_tokens": 7}
        assert schema is recipe_stock.DishResult
        assert json.loads(prompt)["references"][0]["parts"] == core
        recipe = sample(title, [core], [side])
        recipe.steps = [core + " 손질하기", side + " 넣기"]
        return schema(recipe=proposal(recipe)), {"prompt_tokens": 11}

    monkeypatch.setattr(bridge, "call", read)
    monkeypatch.setattr(harness, "structured", model)
    body = harness.Input(
        request_id=uuid4(),
        message=message,
        history=[dict(question="재고", answer="남은반찬", kind="inventory")],
    )
    assert asyncio.run(house_answers.resolve(message, None)) is None
    usage = {}
    card = asyncio.run(chat.respond(body, None, asyncio.Queue(), usage))
    assert calls == ["Decision", "get_inventory", "find_recipes", "DishResult"]
    assert usage["prompt_tokens"] == 18
    assert card.type == "recipe" and core in card.message and "어려워요" in card.message
    assert card.data["recipe"]["title"] == title
    assert card.data["recipe"]["available"] == [side + " 2개"]
    assert card.data["recipe"]["extra"] == [core + " 1개"]


@pytest.mark.parametrize(
    "title,core", [("모츠나베", "소곱창"), ("라자냐", "라자냐면"), ("미역국", "미역")]
)
def test_reject_wrong_dish_missing_core_and_conflicts(title, core):
    target = dialogue.Dish(name=title, core=[core])
    recipe = sample(title, ["우유", "장아찌"], [])
    recipe.steps = [core + " 준비", "냄비에 넣기"]

    def check(**kw):
        return recipe_stock.checked(
            recipe, [lot(core)], target, kw.get("prefs", {}), kw.get("profile", {})
        )

    assert check().state == "needs_input"
    recipe = sample(title, [core], [])
    assert check().state == "needs_input"
    recipe.steps = [core + " 손질", "냄비에 넣기"]
    assert "모두 있어요" in check().message
    assert check(prefs={"avoid": core}).state == "needs_input"
    assert check(profile={"냄비": "없음"}).state == "needs_input"
    recipe.title = title + " 스타일"
    assert check().state == "needs_input"
    assert not recipe_stock.valid_core(dialogue.Dish(name=title, core=[]))


def test_dish_must_come_from_question_or_selected_recipe():
    body = harness.Input(
        request_id=uuid4(),
        message="아까 고른 거 레시피 다시 줘",
        history=[
            dict(
                question="저녁 추천",
                kind="recipe",
                answer="추천",
                selected="감자전 · 감자 2개 · 소금 한 꼬집",
                choices=["감자전", "두부전"],
            )
        ],
    )
    dish = dialogue.Dish(name="감자전", core=["감자"])
    assert dish.grounded(body, [0])
    assert not dish.grounded(body, [])
    assert not dialogue.Dish(name="두부전", core=["두부"]).grounded(body, [0])
    assert not dialogue.Dish(name="소금", core=["소금"]).grounded(body, [0])
    assert "소금" in next(dialogue.history(body))["selected"]
    assert dialogue.selected_title(body.history[0]) == "감자전"


def test_ingredient_boundaries():
    assert not recipe_stock.used_in_steps("파", ["양파를 넣어요."])
    assert not recipe_stock.used_in_steps("무", ["무침을 만들어요."])
    assert recipe_stock.used_in_steps("파", ["양파와 파를 넣어요."])
    recipe = sample("계란국", ["무", "파", "간장"], ["계란"])
    result = recipe_stock.classify(
        recipe,
        recipe_stock.stock_names(
            [lot(n) for n in ("무청", "양파", "간장소스", "달걀")]
        ),
    )
    assert [i.name for i in result.available] == ["계란"]
    assert [i.name for i in result.extra] == ["무", "파", "간장"]


@pytest.mark.parametrize("failed_source", [False, True])
def test_unlisted_name_uses_provider_schema_and_does_not_stream_recipe_plan(
    monkeypatch, failed_source
):
    import httpx
    from fastapi import HTTPException

    title = "손님요리" + uuid4().hex[:6]
    body = harness.Input(
        request_id=uuid4(), message=f"{title} 레시피랑 모자란 것 알려줄래?"
    )
    requests = []
    monkeypatch.setenv("OPENAI_API_KEY", "fixture")
    monkeypatch.setenv("FOODSAFETY_KEY", "fixture")

    async def read(ctx, name, **kwargs):
        if name == "get_inventory":
            return dict(stock=[lot("토마토"), lot("기타재고")], preferences={}, spent=0)
        assert name == "find_recipes"
        if failed_source:
            raise HTTPException(503)
        return {"items": []}

    def provider(req):
        payload = json.loads(req.content)
        schema = payload["response_format"]["json_schema"]
        requests.append(schema["name"])
        assert schema["strict"] and "기타재고" not in req.content.decode()
        for node in [schema["schema"], *schema["schema"].get("$defs", {}).values()]:
            if node.get("type") == "object":
                assert node["additionalProperties"] is False
                assert set(node["required"]) == set(node["properties"])
        if schema["name"] == "Decision":
            data = dict(
                request=body.message,
                dish=dict(name=title, core=["토마토", "소금"]),
                cooking_quote="레시피",
                method_change_quote="",
                inventory_items=[],
                changes=[],
                ledger=None,
                tool="none",
                facts=[],
                answer="미검증 응답",
                related_turns=[],
                exclude_previous=False,
                use_recipe_sources=False,
                total_minutes=None,
                interval_minutes=None,
                topics=[],
                explain=False,
                choices=None,
            )
            packet = {
                "choices": [
                    {"delta": {"content": json.dumps(data)}, "finish_reason": "stop"}
                ]
            }
            return httpx.Response(
                200,
                headers={"Content-Type": "text/event-stream"},
                text="data: " + json.dumps(packet) + "\n\ndata: [DONE]\n\n",
            )
        assert schema["name"] == "DishResult"
        dish = sample(title, [], ["소금", "토마토"])
        dish.steps = ["토마토 손질하기", "소금 넣기"]
        result = recipe_stock.DishResult(recipe=proposal(dish))
        return httpx.Response(
            200,
            json={
                "choices": [
                    {
                        "finish_reason": "stop",
                        "message": {"content": result.model_dump_json()},
                    }
                ]
            },
        )

    factory = httpx.AsyncClient
    monkeypatch.setattr(bridge, "call", read)
    monkeypatch.setattr(
        httpx,
        "AsyncClient",
        lambda **kw: factory(transport=httpx.MockTransport(provider), **kw),
    )
    queue = asyncio.Queue()
    card = asyncio.run(chat.respond(body, None, queue, {}))
    assert requests == ["Decision", "DishResult"]
    while not queue.empty():
        assert "text_delta" not in queue.get_nowait()
    assert card.data["recipe"]["title"] == title and "소금" in card.message
    assert card.data["recipe"]["available"] == ["토마토 2개"]


def test_exclusion_only_for_missing_ingredients_without_a_usable_lot():
    recipe = sample("무조림", [], ["무", "양파"])
    stock = [
        lot("무", days=-2),
        lot("양파", days=-1),
        lot("양파", days=2),
        lot("대파", days=-1),
    ]
    result = recipe_stock.classify(recipe, recipe_stock.stock_names(stock))
    note = recipe_stock.for_client(result, stock)["stock_note"]
    assert "무" in note and "양파" not in note and "대파" not in note
    assert recipe_stock.used_in_steps("두부", ["두부 위에 양념을 얹어요."])
