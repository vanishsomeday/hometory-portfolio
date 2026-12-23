import asyncio
import json
from uuid import uuid4

import httpx
import pytest

from app import harness, options
from app.bridge import bridge
from app.main import app


def question(text):
    return harness.Input(message=text, request_id=uuid4())


@pytest.mark.parametrize(
    "text,mode",
    [
        ("오늘 뭐 먹지?", "cook"),
        ("배고파", "cook"),
        ("저메추", "cook"),
        ("냉장고 보관법 알려줘", None),
        ("배달로 먹기", "delivery"),
        ("집에서 요리", "cook"),
        ("재고로 메뉴 4개 추천해줘", "cook"),
        ("배고픈데 배달 뭐 시켜?", "delivery"),
        ("냉장고에 뭐 있어?", None),
        ("두부 먹어도 돼?", "advice"),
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


def test_live_context_per_request_and_model_selected_count(monkeypatch):
    """Use real FastAPI routing and provider payloads, with only I/O replaced."""
    uid = str(uuid4())
    jobs = {}
    calls = []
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
        assert name == "get_inventory"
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
        calls.append(payload["messages"][1]["content"])
        name = payload["response_format"]["json_schema"]["name"]

        def option(index):
            label = f"모델 응답 {len(calls)}-{index}"
            if name == "DeliveryMenu":
                return {"label": label, "detail": "배달 안내"}
            assert name == "RecipeMenu"
            return dict(
                title=label,
                minutes=15,
                available=["재료"],
                extra=[],
                prepare="준비",
                cook="조리",
                finish="담기",
            )

        body = {"first": option(1), "second": option(2), "more": None}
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

            original = {"message": "오늘 뭐 먹지?", "request_id": str(uuid4())}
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
                headers={"X-Local-Only": "true"},
            )
            card = json.loads(
                walk.text.split("event: component\ndata: ")[1].splitlines()[0]
            )
            assert card["type"] == "walk" and card["data"] == {
                "origin": "서울시청",
                "minutes": 30,
            }
            assert len(calls) == 5

    asyncio.run(run())


def test_bad_model_output_is_not_replaced_with_preset_recipes(monkeypatch):
    async def fail(*args):
        raise harness.ProviderError("model_unavailable")

    monkeypatch.setattr(harness, "structured", fail)
    with pytest.raises(harness.ProviderError):
        asyncio.run(harness.cook_recipe("오늘 뭐 먹지?"))
    with pytest.raises(harness.ProviderError):
        harness.distinct(["같은 이름", "같은이름"])
    with pytest.raises(harness.ProviderError):
        harness.distinct(["A", "B", "C"])


@pytest.mark.parametrize(
    "text,expected",
    [
        ("배달 시킬까", "delivery"),
        ("면요리 먹고 싶어", "delivery"),
        ("배달 면요리 먹고 싶다고", "delivery"),
        ("국물 있는 걸로", "delivery"),
        ("배달 말고 집에서 요리", "cook"),
        ("1번으로 어떻게 주문해?", None),
        ("산책 루트 추천해줄래?", "walk"),
        ("청소 어떻게 할까?", "advice"),
    ],
)
def test_switching(text, expected):
    body = harness.Input(
        request_id=uuid4(),
        message=text,
        history=[
            dict(
                kind="delivery",
                question="배달",
                answer="고르세요",
                choices=["A", "B"],
                selected="A",
            )
        ],
    )
    assert options.route(body) == expected


def test_context_is_bounded_and_private():
    from app.chat import contextual

    history = [
        dict(
            question="욕실 청소", answer="순서", kind="comparison", selected="타일 닦기"
        ),
        dict(question="비공개 출발지", answer="개인 주소", kind="walk", minutes=45),
    ]
    body = harness.Input(request_id=uuid4(), message="더 짧게", history=history)
    assert options.walk_request(body) == {"minutes": 35, "origin": ""}
    prompt = contextual(body, "다음")
    assert (
        "타일 닦기" in prompt and "비공개" not in prompt and "개인 주소" not in prompt
    )
    assert contextual(question("새 주제"), "다음") == "다음"
    with pytest.raises(ValueError):
        harness.Input(request_id=uuid4(), message="질문", history=history * 5)


def test_refinement_switch_and_recall():
    from app.chat import contextual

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

    def prompt(text):
        body = harness.Input(request_id=uuid4(), message=text, history=history)
        return contextual(body, text)

    refined = prompt("매운 거 빼고 국물 없는 걸로")
    assert "면요리" in refined and "잔치국수" not in refined
    assert "잔치국수" in prompt("이거 말고 다른 메뉴")
    history[-1]["selected"] = "콩국수"
    assert "콩국수" in prompt("그걸로 할게. 주문 요청사항 한 줄로 써줘")
    cleaning = "이제 욕실 청소할래. 10분밖에 없고 도구는 수건뿐이야. 어디부터 할까?"
    assert prompt(cleaning) == cleaning
    history.append(
        dict(kind="comparison", question=cleaning, answer="선택", selected="세면대")
    )
    plan = prompt("그걸로 할게. 2분씩 나눠서 순서 알려줘")
    assert all(k in plan for k in ("세면대", "수건", "10분", "2분"))
    assert "콩국수" not in plan and "배달" not in plan
    recall = "아까 배달로 고른 게 뭐였지?"
    assert "콩국수" in prompt(recall)
    assert (
        options.route(
            harness.Input(request_id=uuid4(), message=recall, history=history)
        )
        is None
    )
    assert "세면대" not in prompt("다른 질문인데 여행지 추천해줘")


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
    slots = options.time_slots(body)
    assert slots == [(0, 2), (2, 4), (4, 6), (6, 8), (8, 10)]
    assert options.time_slots(question("11분을 5분씩 나눠줘"))[-1] == (10, 11)

    async def generate(message, system, schema):
        assert len(schema.model_json_schema()["required"]) == 5
        return schema(**{f"step{i}": f"동작{i}" for i in range(1, 6)}), {}

    monkeypatch.setattr(harness, "structured", generate)
    plan, _ = asyncio.run(harness.timed_plan("선택", slots))
    assert plan.message.splitlines()[-1] == "8~10분 · 동작5"


def test_reject_conditional_delivery():
    assert options.restricted_delivery(question("매운 거 빼고 국물 없는 걸로"))
    pool = harness.DeliveryPool(
        question="메뉴",
        first=dict(label="A", detail="양념을 빼고 주문"),
        second=dict(label="B", detail="순한 면"),
        more=dict(
            first=dict(label="C", detail="맵기 변경 요청"),
            second=dict(label="D", detail="간장 볶음면"),
        ),
    )
    assert [x["label"] for x in pool.filtered().data["options"]] == ["B", "D"]
    pool.second.detail = "변경 필요"
    assert pool.filtered().state == "needs_input"


def test_noodles_survive_refinement():
    from app.chat import contextual

    body = harness.Input(
        request_id=uuid4(),
        message="맵지 않고 국물 없는 걸로",
        history=[
            dict(kind="inventory", question="냉장고에 뭐 있지", answer="즉석밥"),
            dict(kind="delivery", question="면요리 먹고 싶어", answer="골라줘"),
        ],
    )
    assert options.noodles_only(body)
    assert "즉석밥" not in contextual(body, body.message)
    pool = harness.DeliveryPool(
        question="메뉴",
        first=dict(label="두부 간장 덮밥", detail="간장"),
        second=dict(label="비빔국수", detail="순한 면"),
        more=dict(
            first=dict(label="볶음면", detail="간장"),
            second=dict(label="비빔밥", detail="두부"),
        ),
    )
    assert [o["label"] for o in pool.filtered(noodles=True).data["options"]] == [
        "비빔국수",
        "볶음면",
    ]
    assert not options.noodles_only(
        body.model_copy(update={"message": "면 말고 밥으로"})
    )


@pytest.mark.parametrize(
    "question,minutes",
    [
        ("서울역에서 한 시간 반 산책 코스 추천해 줘", 90),
        ("두 시간 10분 걷기 코스", 130),
        ("그럼 20분만 걸을래", 20),
        ("15분으로 바꿔줘", 15),
        ("그럼 20분만 요리할래", None),
    ],
)
def test_walk_time_followup(question, minutes):
    body = harness.Input(
        request_id=uuid4(),
        message=question,
        history=[dict(kind="walk", question="산책", answer="출발지", minutes=45)],
    )
    result = options.walk_request(body)
    assert (result["minutes"] if result else None) == minutes
