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
            cooking_quote="",
            method_change_quote="",
            interval_minutes=None,
            origin="",
            topics=[],
            explain=False,
            answer="",
            choices=None,
        )
        | overrides
    )


def question(text):
    return harness.Input(message=text, request_id=uuid4())


def meal(body, exclude=True):
    return dialogue.Meal(
        tool="delivery",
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
            cook | dict(tool="delivery", related_turns=[0]),
            dict(tool="prepare_walk", origin="서울시청", total_minutes=30),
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
            if name == "DeliveryMenu":
                return {"label": label, "detail": "배달 안내"}
            if name == "DeliveryPool":
                return dict(
                    label=label,
                    detail="메뉴",
                    matches_category=True,
                    violations=[],
                    requires_change=False,
                )
            assert name == "RecipeMenu"
            return dict(
                title=label,
                minutes=15,
                available=[dict(name="재료", amount="1개")],
                extra=[],
                steps=["준비", "조리", "담기"],
            )

        body = {"first": option(1), "second": option(2), "more": None}
        if name == "DeliveryPool":
            body = dict(
                question="추천",
                category="면",
                conditions=["면"],
                candidates=[option(1), option(2)],
            )
        if len(calls) in (1, 4):
            body["more"] = {"first": option(3), "second": option(4)}
        if name == "DeliveryMenu":
            body["question"] = "배달 메뉴를 고르세요"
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
            await ask({"request_id": str(uuid4()), "action": "delivery"}, 4)
            assert len(calls) == 4
            for prompt in calls[1:3]:
                assert "소면" not in prompt
                assert all(
                    word in prompt
                    for word in ("감자", "담백한 맛", "고수", "냄비", "6500")
                )

            assert all(word not in calls[3] for word in ("감자", "냄비", "stock"))
            assert all(word in calls[3] for word in ("담백한 맛", "고수", "6500"))
            history = [
                dict(
                    kind="delivery",
                    question="배달 시킬까",
                    answer="추천",
                    choices=["우동", "피자"],
                    selected="우동",
                )
            ]
            card = await ask(
                {
                    "message": "면요리 먹고 싶어",
                    "request_id": str(uuid4()),
                    "history": history,
                },
                2,
            )
            assert card["type"] == "delivery"
            assert all(
                x in calls[-1] for x in ["우동", "배달 시킬까", "면요리 먹고 싶어"]
            )
            walk = await c.post(
                "/chat",
                json={
                    "message": "서울시청에서 30분 산책 루트 추천해줄래?",
                    "request_id": str(uuid4()),
                    "history": history,
                },
            )
            card = json.loads(
                walk.text.split("event: component\ndata: ")[1].splitlines()[0]
            )
            assert card["type"] == "walk" and card["data"] == {
                "origin": "서울시청",
                "minutes": 30,
            }
            assert len(calls) == 5
            assert '"source": "model"' in walk.text
            assert list(jobs.values())[-1]["result"]["data"]["origin"] == ""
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
        dict(question="비공개 출발지", answer="개인 주소", kind="walk", minutes=45),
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
            kind="delivery",
            question="배달 시킬까?",
            answer="선택",
            choices=["찌개", "치킨"],
        ),
        dict(
            kind="delivery",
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
    assert not excluded and "면요리" in prompt and "배달 시킬까" not in prompt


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
                kind="delivery",
                question="면요리 먹고 싶어",
                answer="추천",
                choices=["잔치국수", "콩국수"],
            ),
            dict(
                kind="delivery",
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
    for category in ["면", "샐러드", "빵"]:

        def candidate(
            label, kind=category, expected=category, change=False, flags=(True, True)
        ):
            return dict(
                label=label,
                matches_category=kind == expected,
                detail="기본 조리",
                requires_change=change,
                violations=[] if flags == (True, True) else ["미충족"],
            )

        pool = harness.DeliveryPool(
            question="메뉴",
            category=category,
            conditions=["순한 맛", "국물 없음"],
            candidates=[
                candidate("주문변경", change=True),
                candidate("두부 덮밥", "밥"),
                candidate("볶음면"),
                candidate("맵다", flags=(False, True)),
                candidate("누락", flags=(True,)),
                candidate("A"),
                candidate("B"),
            ],
        )
        assert [o["label"] for o in pool.filtered(excluded).data["options"]] == [
            "A",
            "B",
        ]
        assert pool.filtered((*excluded, "B")).state == "needs_input"


def test_direct_advice_and_context():
    assert harness.Advice(answer="설명", choices=None).render().type == "chat"
    body = harness.Input(
        request_id=uuid4(),
        message="다른 거",
        history=[
            dict(
                kind="delivery",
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


def test_conditional_description_and_duplicate_constraints():
    def candidate(label, detail):
        return dict(
            label=label,
            matches_category=True,
            requires_change=False,
            violations=[],
            detail=detail,
        )

    pool = harness.DeliveryPool(
        category="면요리",
        conditions=["면 요리", "순한 맛", "순한맛"],
        question="추천",
        candidates=[
            candidate("A", "매운 양념 대신 다른 양념 사용"),
            candidate("B", "기본 조리"),
            candidate("C", "기본 조리"),
        ],
    )
    card = pool.filtered()
    assert card.data["constraints"] == ["면요리", "순한 맛"]
    assert [x["label"] for x in card.data["options"]] == ["B", "C"]


def test_activity_after_delivery_cancellation():
    body = harness.Input(
        request_id=uuid4(),
        message="내일 저녁 7시에 뭐하지?",
        history=[
            dict(kind="delivery", question="배달 추천", answer="추천"),
            dict(kind="chat", question="배달 안 시킬래", answer="취소"),
        ],
    )
    assert [t["question"] for t in dialogue.history(body)] == [
        "배달 추천",
        "배달 안 시킬래",
    ]


def test_insufficient_candidates_keep_context():
    result = harness.DeliveryPool(
        category="면", conditions=["순한 맛"], question="추천", candidates=[]
    ).filtered()
    assert result.type == "delivery" and result.state == "needs_input"
    turn = harness.PriorTurn(
        kind=result.type,
        question="순한 면으로",
        answer=result.message,
        constraints=result.data["constraints"],
    )
    body = harness.Input(request_id=uuid4(), message="그럼 다른 거", history=[turn])
    assert "순한 맛" in dialogue.meal_context(body, meal(body))[0]


@pytest.mark.parametrize(
    "action",
    [
        {"tool": "delete"},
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


@pytest.mark.parametrize(
    "message,quote,method",
    [
        ("면으로", "", "delivery"),
        ("다른 면", "직접 만들래", "delivery"),
        ("이젠 직접 만들래", "직접 만들래", "cook"),
    ],
)
def test_method_switch_evidence(message, quote, method):
    body = harness.Input(
        request_id=uuid4(),
        message=message,
        history=[dict(kind="delivery", question="주문", answer="추천")],
    )
    decision = dialogue.Decision(
        **decision_args(tool="cook", request="추천", method_change_quote=quote)
    )
    assert decision.resolve(body).tool == method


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
        "delivery",
    ]
    for method in ("cook", "delivery"):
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
        assert action.tool == method and "10분" in action.request


@pytest.mark.parametrize("tool", ["meal_selection", "delivery", "cook"])
def test_explicit_home_cooking_beats_method_prompt_and_previous_delivery(tool):
    body = harness.Input(
        request_id=uuid4(),
        message="두부로 뭐 해먹을까?",
        history=[dict(kind="delivery", question="주문", answer="추천")],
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
