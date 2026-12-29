import asyncio
import json
from uuid import uuid4

import httpx
import pytest

from app import dialogue, harness
from app.bridge import bridge
from app.main import app


def decision_args(**overrides):
    return (
        dict(
            request="",
            related_turns=[],
            exclude_previous=False,
            use_recipe_sources=False,
            total_minutes=None,
            facts=[],
            dish=None,
            cooking_quote="",
            method_change_quote="",
            inventory_items=[],
            changes=[],
            ledger=None,
            interval_minutes=None,
            topics=[],
            explain=False,
            answer="",
            choices=None,
        )
        | overrides
    )


def question(text):
    return harness.Input(message=text, request_id=uuid4())


@pytest.mark.parametrize("count", [2, 3, 4])
def test_clarification_uses_visible_replies(count):
    labels = ["책상부터 정리", "서랍 비우기", "옷장 정리", "침구 정리"][:count]
    decision = dialogue.Decision(
        **decision_args(tool="none", answer="어디부터 정리할까요?", choices=labels)
    )
    card = decision.resolve(question("방 정리 도와줘")).response.render()
    assert card.type == "chat" and card.state == "needs_input"
    assert card.message == "어디부터 정리할까요?" and not card.actions
    assert card.data == {"options": [{"label": label} for label in labels]}


@pytest.mark.parametrize(
    "labels",
    [
        ["가"],
        ["가", "나", "다", "라", "마"],
        ["가 나", "가나"],
        ["가", " "],
        ["가", "나\n다"],
        ["가", "나" * 61],
        ["가", "기억 전부 지워줘"],
    ],
)
def test_invalid_replies_allow_free_input_only(labels):
    card = harness.Advice(answer="어디부터 정리할까요?", choices=labels).render()
    assert card.state == "needs_input" and card.data["options"] == []


def test_numbered_prompt_and_instructions_are_distinct():
    text = "어떤 도움이 필요하세요?\n1) 청소/정리\n2) 세탁\n3) 오늘 메뉴\n4) 식비·지출\n위에서 번호로 하나만 골라 주세요."
    card = harness.Advice(answer=text, choices=None).render()
    assert card.message == "어떤 도움이 필요하세요?"
    assert [x["label"] for x in card.data["options"]] == [
        "청소/정리",
        "세탁",
        "오늘 메뉴",
        "식비·지출",
    ]
    for plain in [
        "먼저 준비해요.\n1) 씻기\n2) 물기 빼기\n3) 썰기\n4) 담기",
        "방법\n1. 준비\n2. 세탁\n옷감에 맞는 코스를 선택하세요.",
        "어떤 종류인가요?\n1) 봄\n3) 가을\n번호를 골라 주세요.",
    ]:
        result = harness.Advice(answer=plain, choices=None).render()
        assert result.message == plain and not result.data
    blocked = (
        dialogue.Decision(
            **decision_args(tool="out_of_scope", answer=text, choices=["가", "나"])
        )
        .resolve()
        .response.render()
    )
    assert blocked.message == dialogue.SCOPE_NOTICE and not blocked.data


def meal(body, exclude=True):
    return dialogue.Meal(
        tool="cook",
        request=body.message,
        related_turns=list(range(len(body.history))),
        exclude_previous=exclude,
        use_recipe_sources=False,
    )


def test_alternatives(monkeypatch):
    async def generate(message, system, schema):
        assert "청소" in message
        return schema(
            answer="어디부터 청소할까요?",
            choices=dict(
                first={"label": "주방", "detail": "싱크대 정리"},
                second={"label": "욕실", "detail": "타일 닦기"},
            ),
        ), {}

    monkeypatch.setattr(harness, "structured", generate)
    card, _ = asyncio.run(harness.alternatives("청소 어떻게 할까?", "advice"))
    assert [x["label"] for x in card.data["options"]] == ["주방", "욕실"]


def test_live_context_per_request_and_model_selected_count(monkeypatch):
    """Use real FastAPI routing and provider payloads, with only I/O replaced."""
    uid = str(uuid4())
    jobs = {}
    calls = []
    cook = dict(
        tool="cook",
        request="추천",
        related_turns=[],
        exclude_previous=False,
        use_recipe_sources=False,
    )
    decisions = iter(
        [
            cook,
            cook,
        ]
    )
    current = {
        "stock": [
            {"name": n, "quantity": 1, "unit": "보유분"}
            for n in ("두부", "계란", "간장", "소면 (미조리)", "즉석밥")
        ],
        "preferences": {},
        "spent": 0,
    }

    async def read(ctx, name):
        if name == "get_chat_profile":
            return {}
        assert str(ctx[0]) == uid
        assert name in ("get_inventory", "get_budget")
        return current

    def upstream(req):
        path = req.url.path
        if path.endswith("/user"):
            return httpx.Response(
                200, json={"id": uid, "app_metadata": {"team5": True}}
            )
        if path.endswith("/ai_usage_logs"):
            return httpx.Response(201)
        if path.endswith("/jobs"):
            if req.method == "POST":
                row = json.loads(req.content)
                jobs[row["request_key"]] = row | {"id": str(uuid4())}
                return httpx.Response(201)
            key = req.url.params["request_key"][3:]
            if req.method == "PATCH":
                jobs[key].update(json.loads(req.content))
            return httpx.Response(200, json=[jobs[key]] if key in jobs else [])
        assert path == "/v1/chat/completions"
        payload = json.loads(req.content)
        if payload["response_format"]["json_schema"]["name"] == "Decision":
            action = next(decisions)
            return httpx.Response(
                200,
                json={
                    "choices": [
                        {
                            "finish_reason": "stop",
                            "message": {"content": json.dumps(decision_args(**action))},
                        }
                    ]
                },
            )
        calls.append(payload["messages"][1]["content"])
        name = payload["response_format"]["json_schema"]["name"]

        def option(index):
            label = f"모델 응답 {len(calls)}-{index}"
            assert name == "RecipeMenu"
            return dict(
                title=label,
                common_name=None,
                minutes=15,
                ingredients=[dict(name="재료", amount="1개")],
                unrequested_variation=False,
                steps=["준비", "조리", "담기"],
            )

        body = {"first": option(1), "second": option(2), "more": None}
        if len(calls) == 1:
            body["more"] = {"first": option(3), "second": option(4)}
        return httpx.Response(
            200,
            json={
                "choices": [
                    {"finish_reason": "stop", "message": {"content": json.dumps(body)}}
                ]
            },
        )

    factory = httpx.AsyncClient

    def mock_client(**kwargs):
        return factory(transport=httpx.MockTransport(upstream), **kwargs)

    monkeypatch.setattr(bridge, "call", read)
    monkeypatch.setattr(httpx, "AsyncClient", mock_client)
    monkeypatch.setenv("SUPABASE_URL", "https://db.invalid")
    monkeypatch.setenv("SUPABASE_PUBLISHABLE_KEY", "mock")
    monkeypatch.setenv("OPENAI_API_KEY", "mock")

    async def run():
        async with factory(
            transport=httpx.ASGITransport(app=app),
            base_url="https://test.invalid",
            headers={"Authorization": "Bearer mock"},
        ) as c:

            async def ask(body, expected):
                r = await c.post("/chat", json=body)
                card = json.loads(
                    r.text.split("event: component\ndata: ")[1].splitlines()[0]
                )
                choices = card["data"]["options"]
                assert [item["label"] for item in choices] == [
                    f"모델 응답 {len(calls)}-{i + 1}" for i in range(expected)
                ]
                return card

            original = {"message": "집에서 뭐 만들어 먹지?", "request_id": str(uuid4())}
            local = await c.post(
                "/chat", json=original, headers={"X-Local-Only": "true"}
            )
            assert local.status_code == 409 and not calls
            first = await ask(original, 4)
            assert len(calls) == 1 and "소면" in calls[0]
            assert await ask(original, 4) == first and len(calls) == 1
            current["stock"] = [{"name": "감자", "quantity": 3, "unit": "개"}]
            current["preferences"] = {
                "likes": "담백한 맛",
                "avoid": "고수",
                "tools": "냄비",
                "weekly": 8000,
            }
            current["spent"] = 1500
            await ask(original | {"request_id": str(uuid4())}, 2)
            await ask({"request_id": str(uuid4()), "action": "cook"}, 2)
            assert len(calls) == 3
            for prompt in calls[1:3]:
                assert "소면" not in prompt
                assert all(
                    word in prompt
                    for word in ("감자", "담백한 맛", "고수", "냄비", "6500")
                )

            assert next(decisions, None) is None

    asyncio.run(run())


def test_bad_model_output_is_not_replaced_with_preset_recipes(monkeypatch):
    async def fail(*args):
        raise harness.ProviderError("model_unavailable")

    monkeypatch.setattr(harness, "structured", fail)
    with pytest.raises(harness.ProviderError):
        asyncio.run(harness.cook_recipe("집에서 뭐 만들어 먹지?"))
    with pytest.raises(harness.ProviderError):
        harness.distinct(["같은 이름", "같은이름"])
    with pytest.raises(harness.ProviderError):
        harness.distinct(["A", "B", "C"])


def test_context_is_bounded_and_private():

    history = [
        dict(
            question="욕실 청소", answer="순서", kind="comparison", selected="타일 닦기"
        ),
        dict(question="영수증 등록", answer="개인 주소", kind="receipt"),
    ]
    body = harness.Input(request_id=uuid4(), message="더 짧게", history=history)
    prompt = str(list(dialogue.history(body)))
    assert (
        "타일 닦기" in prompt and "비공개" not in prompt and "개인 주소" not in prompt
    )
    assert list(dialogue.history(question("새 주제"))) == []
    with pytest.raises(ValueError):
        harness.Input(request_id=uuid4(), message="질문", history=history * 5)


def test_refinement_switch_and_recall():

    history = [
        dict(
            kind="recipe",
            question="뭐 만들까?",
            answer="선택",
            choices=["찌개", "치킨"],
        ),
        dict(
            kind="recipe",
            question="면요리 먹고 싶어",
            answer="선택",
            choices=["잔치국수", "콩국수"],
        ),
    ]

    body = harness.Input(request_id=uuid4(), message="다른 메뉴", history=history)
    prompt, excluded = dialogue.meal_context(body, meal(body))
    assert excluded == ["찌개", "치킨", "잔치국수", "콩국수"]
    action = meal(body, False)
    action.related_turns = [1, 999, -1]
    prompt, excluded = dialogue.meal_context(body, action)
    assert not excluded and "면요리" in prompt and "뭐 만들까" not in prompt


def test_plan_has_all_intervals(monkeypatch):
    body = harness.Input(
        request_id=uuid4(),
        message="그걸로 2분씩 나눠줘",
        history=[
            dict(
                kind="comparison",
                question="욕실 청소 10분 수건만",
                answer="어디부터?",
                selected="세면대",
            )
        ],
    )
    assert "세면대" in str(list(dialogue.history(body)))
    slots = dialogue.time_slots(10, 2)
    assert slots == [(0, 2), (2, 4), (4, 6), (6, 8), (8, 10)]
    assert dialogue.time_slots(11, 5)[-1] == (10, 11)

    async def generate(message, system, schema):
        assert len(schema.model_json_schema()["required"]) == 5
        return schema(**{f"step{i}": f"동작{i}" for i in range(1, 6)}), {}

    monkeypatch.setattr(harness, "structured", generate)
    plan, _ = asyncio.run(harness.timed_plan("선택", slots))
    assert plan.message.splitlines()[-1] == "8~10분 · 동작5"


def test_constraints_survive_more_and_categories_are_generic():
    body = harness.Input(
        request_id=uuid4(),
        message="다른 거",
        history=[
            dict(kind="inventory", question="냉장고", answer="즉석밥"),
            dict(
                kind="recipe",
                question="면요리 먹고 싶어",
                answer="추천",
                choices=["잔치국수", "콩국수"],
            ),
            dict(
                kind="recipe",
                question="맵지 않고 국물 없는 걸로",
                answer="추천",
                choices=["간장국수", "볶음면"],
            ),
        ],
    )
    prompt, excluded = dialogue.meal_context(body, meal(body))
    assert json.loads(prompt)["requests"] == [
        "면요리 먹고 싶어",
        "맵지 않고 국물 없는 걸로",
    ]
    assert "즉석밥" not in prompt


def test_direct_advice_and_context():
    assert harness.Advice(answer="설명", choices=None).render().type == "chat"
    body = harness.Input(
        request_id=uuid4(),
        message="다른 거",
        history=[
            dict(
                kind="recipe",
                question="이번엔 다른 메뉴",
                answer="추천",
                constraints=["비건", "차가운 음식"],
                choices=["A", "B"],
            )
        ],
    )
    state = json.loads(dialogue.meal_context(body, meal(body))[0])
    assert state["constraints"] == ["비건", "차가운 음식"] and state["excluded"] == [
        "A",
        "B",
    ]


@pytest.mark.parametrize(
    "action",
    [
        {"tool": "delete"},
        {"tool": "delivery"},
        {"tool": "prepare_walk"},
        {"tool": "get_inventory", "user_id": "someone"},
        {"tool": "get_walk_routes", "lat": 37},
        {
            "tool": "search_guides",
            "topics": ["raw SQL"],
            "question": "Q",
            "explain": False,
        },
        {"tool": "prepare_walk", "origin": "A", "total_minutes": "30"},
    ],
)
def test_reject_untrusted_arguments(action):
    with pytest.raises(ValueError):
        dialogue.Decision(**decision_args(**action)).resolve()


def test_usage_and_private_context(monkeypatch):
    from app import chat

    body = harness.Input(
        request_id=uuid4(),
        message="그럼 나눠줘",
        history=[
            dict(question="식비", answer="비공개 금액", kind="budget"),
            dict(question="재고", answer="비공개 재료", kind="inventory"),
            dict(
                question="청소 10분 수건만",
                answer="선택",
                kind="comparison",
                selected="거울",
            ),
        ],
    )

    async def structured(message, system, schema):
        assert "비공개" not in message and "거울" in message
        return schema(
            **decision_args(
                tool="timed_plan",
                request="거울 청소",
                total_minutes=10,
                interval_minutes=5,
            )
        ), dict(prompt_tokens=50, completion_tokens=20)

    async def timed(message, slots):
        assert "수건만" in message and "거울" in message and "비공개" not in message
        assert slots == [(0, 5), (5, 10)]
        return harness.card("chat", "계획"), dict(
            prompt_tokens=40, completion_tokens=30
        )

    monkeypatch.setattr(harness, "structured", structured)
    monkeypatch.setattr(harness, "timed_plan", timed)
    usage = {}
    assert (
        asyncio.run(chat.respond(body, None, asyncio.Queue(), usage)).message == "계획"
    )
    assert usage == dict(prompt_tokens=90, completion_tokens=50)
    assert not dialogue.time_slots(10, 0) and not dialogue.time_slots(80, 1)


def test_recall_without_reopening_tools():
    action = dialogue.Decision(
        **decision_args(tool="none", request="선택 확인", answer="우동을 골랐어요.")
    ).resolve()
    assert action.response.render().message == "우동을 골랐어요."


def test_hungry_before_method_selection(monkeypatch):
    from app import chat

    body = question("배고파")

    async def structured(payload, system, schema):
        assert "meal_selection" in system and json.loads(payload)["current"] == "배고파"
        return schema(**decision_args(tool="meal_selection")), {}

    async def forbidden(*args, **kwargs):
        pytest.fail("premature data read")

    monkeypatch.setattr(harness, "structured", structured)
    monkeypatch.setattr(bridge, "call", forbidden)
    card = asyncio.run(chat.respond(body, None, asyncio.Queue(), {}))
    assert card.type == "meal_selection" and [a.id for a in card.actions] == [
        "cook",
        "clear_fridge",
    ]
    for method in ("cook", "clear_fridge"):
        follow = harness.Input(
            request_id=uuid4(),
            action=method,
            history=[
                dict(
                    kind=card.type, question="10분 안에 먹고 싶어", answer=card.message
                )
            ],
        )
        action, _ = asyncio.run(dialogue.decide(follow))
        assert action.tool == method
        assert "10분" in action.request


@pytest.mark.parametrize("tool", ["meal_selection", "cook"])
def test_explicit_home_cooking_beats_method_prompt(tool):
    body = harness.Input(
        request_id=uuid4(),
        message="두부로 뭐 해먹을까?",
    )
    decision = dialogue.Decision(
        **decision_args(tool=tool, request=body.message, cooking_quote="뭐 해먹을까")
    )
    action = decision.resolve(body)
    assert action.tool == "cook"
    context, _ = dialogue.meal_context(body, action)
    assert "두부" in json.loads(context)["request"]
    assert json.loads(context)["requests"] == []


def test_unquoted_cooking_evidence_does_not_override_hunger():
    decision = dialogue.Decision(
        **decision_args(tool="meal_selection", cooking_quote="만들어 먹을까")
    )
    assert decision.resolve(question("배고파")).tool == "meal_selection"


@pytest.mark.parametrize(
    "text,food_only,expected",
    [
        ("저번 주 지출", False, "지출은 총 13,000원"),
        ("저번 주 식비 계산해줘", True, "식비는 총 8,000원"),
    ],
)
def test_previous_week_ledger_routing(monkeypatch, text, food_only, expected):
    from datetime import date

    from app import chat, food, rotation

    client = object()
    calls = []
    monkeypatch.setattr(rotation, "today", lambda: date(2026, 12, 29))

    async def generate(payload, system, schema):
        calls.append("decision")
        assert json.loads(payload)["current"] == text
        assert (
            "get_budget" not in schema.model_json_schema()["properties"]["tool"]["enum"]
        )
        assert "13,000" not in payload
        return schema(
            **decision_args(
                tool="ledger",
                ledger=dict(
                    operation="total",
                    period=dict(unit="week", offset=-1),
                    food=food_only,
                    delivery=False,
                    label="",
                    amount_quote="",
                    days=None,
                ),
            )
        ), {}

    async def read(token, method, args):
        assert token is client
        calls.append(method)
        assert args == dict(first_day="2026-12-21", last_day="2026-12-27")
        return [
            dict(
                merchant="마트",
                lines=[
                    dict(name="쌀", amount=8000, food=True),
                    dict(name="휴지", amount=5000, food=False),
                ],
            )
        ]

    monkeypatch.setattr(harness, "structured", generate)
    monkeypatch.setattr(food, "rpc", read)
    body = harness.Input(
        message=text,
        request_id=uuid4(),
        history=[dict(kind="budget", question="저번 주 지출", answer="13,000원")]
        if food_only
        else [],
    )
    action, _ = asyncio.run(dialogue.decide(body))
    result = asyncio.run(
        chat.render(body, (None, client), asyncio.Queue(), {}, action, {})
    )
    assert calls == ["decision", "expense_period"]
    assert result.type == "budget" and expected in result.message
    assert "2026-12-21 ~ 2026-12-27" in result.message
    assert "이번 주" not in result.message and "예산" not in result.message
    if food_only:
        assert "13,000" not in result.message and "생활용품" not in result.message


@pytest.mark.parametrize("offset,tool", [(0, "get_budget"), (-1, "ledger")])
def test_weekly_balance_does_not_override_history(offset, tool):
    action = dialogue.Decision(
        **decision_args(
            tool="ledger",
            ledger=dict(
                operation="balance",
                period=dict(unit="week", offset=offset),
                food=True,
                delivery=False,
                label="",
                amount_quote="",
                days=None,
            ),
        )
    ).resolve()
    assert action.tool == tool


@pytest.mark.parametrize(
    "question_text", ["아까 내가 뭐 골랐지?", "방금 한 선택을 다시 말해 줘"]
)
def test_recall_uses_method_until_candidate_selected(question_text):
    body = question(question_text)
    body.history = [
        harness.PriorTurn(kind="meal_selection", question="배고파", answer="방식 선택"),
        harness.PriorTurn(
            kind="recipe",
            question="집에서 요리",
            answer="메뉴 선택",
            choices=["달걀밥", "가지구이"],
        ),
    ]
    action = dialogue.Decision(
        **decision_args(tool="recall_selection", answer="달걀밥")
    )
    text = action.resolve(body).response.answer
    assert "집에서 요리" in text and "달걀밥" not in text
    body.history[-1].selected = "가지구이 · 가지 1개"
    assert "가지구이" in action.resolve(body).response.answer
    body.history[-1].selected = "다른 요리"
    assert "다른 요리" not in action.resolve(body).response.answer


@pytest.mark.parametrize(
    "prompt,conditions",
    [
        ("안 맵고 국물 없는 배달 추천해줘", ["안 매운", "국물 없는"]),
        ("면 빼고 차갑게 먹는 걸 주문하고 싶어", ["면 제외", "찬 요리"]),
    ],
)
def test_takeout_requires_full_condition_check(prompt, conditions):
    options = dict(
        conditions=conditions,
        candidates=[
            dict(label=str(i), detail="설명", matches=flags)
            for i, flags in enumerate(
                [[True, False], [True], [True, True], [True, True]]
            )
        ],
    )
    decision = dialogue.Decision(
        **decision_args(tool="suggest_takeout", choices=options)
    )
    card = decision.resolve(question(prompt)).response.render()
    assert card.type == "comparison"
    assert [x["label"] for x in card.data["options"]] == ["2", "3"]
    decision.choices.candidates = decision.choices.candidates[:2]
    assert not decision.resolve(question(prompt)).response.render().data


@pytest.mark.parametrize("indices", [[], [0]])
def test_portion_followup_retains_dish_even_after_unavailable(indices):
    from app import recipe_stock

    dish = dialogue.Dish(name="두부조림", core=["두부"])
    failed = recipe_stock.unavailable(dish)
    body = question("1인분으로")
    body.history = [
        harness.PriorTurn(
            kind=failed.type,
            question="두부조림 2인분 레시피 알려줘",
            answer=failed.message,
        )
    ]
    action = dialogue.Decision(
        **decision_args(tool="cook", dish=dish, related_turns=indices)
    ).resolve(body)
    assert action.dish == dish
    context = json.loads(dialogue.meal_context(body, action)[0])
    assert context["current"] == "1인분으로" and "두부조림" in context["requests"][0]
