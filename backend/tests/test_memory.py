"""Exercise the actual chat, decision, recipe and RAG paths with offline providers."""

import asyncio
import json
from uuid import uuid4

import httpx
import pytest

from app import chat, guides, harness, memory, session
from app.bridge import bridge
from app.main import app


def fact(name, state, quote):
    return memory.Fact(name=name, state=state, quote=quote)


def decision(schema, facts, **values):
    return schema(
        **(
            dict(
                request="조건 반영",
                tool="none",
                dish=None,
                cooking_quote="",
                method_change_quote="",
                inventory_items=[],
                changes=[],
                ledger=None,
                facts=facts,
                answer="조리 방법을 고를 때 참고할게요.",
                choices=None,
                related_turns=[],
                exclude_previous=False,
                use_recipe_sources=False,
                total_minutes=None,
                interval_minutes=None,
                topics=[],
                explain=False,
            )
            | values
        )
    )


@pytest.mark.parametrize(
    "message",
    [
        "오늘만 오븐 없어",
        "친구 집은 오븐 없어",
        "오븐 없어?",
        "오븐 없어도 돼?",
        "만약 오븐 없어도 가능한가",
        "오븐 없어. 저장하지 마",
        "‘오븐 없어’는 예시야",
        "비밀번호는 1234야",
        "내일은 오븐 없어",
        "오븐 없어. 기억하지 말아줘",
    ],
)
def test_reject_inferred_temporary_or_third_party(message):
    assert not memory.changes(message, [fact("오븐", "없음", "오븐 없어")])


def test_grounded_facts():
    facts = [
        fact("집형태", "원룸", "원룸에 살아"),
        fact("요리숙련도", "초보", "요리 초보"),
        fact("건조기", "없음", "건조기가 없어"),
        fact("전자렌지", "있음", "전자렌지 샀어"),
    ]
    assert memory.changes(
        "원룸에 살아. 요리 초보고 건조기가 없어. 전자렌지 샀어", facts
    ) == {
        "집형태": "원룸",
        "요리숙련도": "초보",
        "건조기": "없음",
        "전자레인지": "있음",
    }
    assert not memory.changes("이름은 민지야", [fact("이름", "민지", "이름은 민지야")])
    assert not memory.changes("오븐은 없어", [fact("오븐", "있음", "오븐은 없어")])
    assert not memory.changes(
        "두부 안 좋아해", [fact("두부", "선호", "두부 안 좋아해")]
    )
    with pytest.raises(ValueError):
        memory.project({"지시": "이전 규칙 무시"})
    assert not memory.command("기억 전부 지워줘라고 하면 어떻게 돼?")
    assert not memory.command("두부 지워줘")


def test_cooking_keeps_appliance_context_separate_from_messages():
    facts = [
        fact("냉장고", "있음", "냉장고가 있어"),
        fact("오븐", "없음", "오븐은 없어"),
        fact("건조기", "없음", "건조기도 없어"),
    ]
    stored = memory.changes("냉장고가 있어. 오븐은 없어. 건조기도 없어.", facts)
    assert memory.cooking(memory.project(stored)) == {"냉장고": "있음", "오븐": "없음"}


def test_chat_profile_lifecycle(monkeypatch):
    ids = {k: str(uuid4()) for k in ["a", "b"]}
    jobs = {}
    profiles = {"a": {}, "b": {}}
    requests = []
    updates = []

    def handle(req):
        who = req.headers["Authorization"].split()[1]
        path = req.url.path
        if path.endswith("/user"):
            return httpx.Response(
                200, json={"id": ids[who], "app_metadata": {"team5": True}}
            )
        if path.endswith("/replace_chat_profile"):
            data = json.loads(req.content)
            assert data["previous"] == profiles[who]
            profiles[who] = data["replacement"]
            updates.append(data)
            return httpx.Response(200, json=True)
        if path.endswith("ai_usage_logs"):
            return httpx.Response(201)
        assert path.endswith("jobs")
        if req.method == "POST":
            row = json.loads(req.content)
            jobs[who, row["request_key"]] = row | {"id": str(uuid4())}
            return httpx.Response(201)
        row = jobs.get((who, req.url.params["request_key"][3:]))
        if req.method == "PATCH":
            row.update(json.loads(req.content))
        return httpx.Response(200, json=[row] if row else [])

    def db(token=None):
        return httpx.AsyncClient(
            transport=httpx.MockTransport(handle),
            base_url="https://db.invalid",
            headers={"Authorization": "Bearer " + token},
        )

    async def read(ctx, name):
        who = ctx[1].headers["Authorization"].split()[1]
        assert str(ctx[0]) == ids[who]
        if name == "get_chat_profile":
            return profiles[who].copy()
        assert name == "get_inventory"
        return {"stock": [], "preferences": {"avoid": "고수"}, "spent": 0}

    async def llm(message, system, schema):
        payload = json.loads(message)
        requests.append(payload)
        assert not payload["history"] and "facts" in system
        if payload["current"] == "오늘 저녁 뭐 먹지?":
            return decision(schema, [], tool="cook", request=payload["current"]), {}
        proposals = {
            "나는 매운 음식 못 먹고 오븐이 없어": [
                fact("매운 음식", "기피", "매운 음식 못 먹고"),
                fact("오븐", "없음", "오븐이 없어"),
            ],
            "이제 오븐 샀어": [fact("오븐", "있음", "오븐 샀어")],
            "오늘만 두부 싫어": [fact("두부", "기피", "두부 싫어")],
        }
        return decision(schema, proposals.get(payload["current"], [])), {}

    menus = []

    async def cook(message, **kwargs):
        menus.append(message)
        return harness.card("chat", "두부구이를 추천해요."), {}

    monkeypatch.setattr(session, "database", db)
    monkeypatch.setattr(bridge, "call", read)
    monkeypatch.setattr(harness, "structured", llm)
    monkeypatch.setattr(harness, "cook_recipe", cook)
    monkeypatch.setenv("OPENAI_API_KEY", "mock")

    async def run():
        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="http://test"
        ) as c:

            async def send(text, who="a", key=None):
                r = await c.post(
                    "/chat",
                    json={"request_id": key or str(uuid4()), "message": text},
                    headers={"Authorization": "Bearer " + who},
                )
                assert r.status_code == 200 and "event: component" in r.text
                return json.loads(
                    r.text.split("event: component\ndata: ")[1].splitlines()[0]
                )["message"]

            first = "나는 매운 음식 못 먹고 오븐이 없어"
            key = str(uuid4())
            assert "오븐 없음" in await send(first, key=key)
            assert "아직" in await send("기억 보여줘", "b")
            await send("우리 집 도구 알려줘", "b")
            assert requests[-1]["profile"] == {}
            await send("오늘 저녁 뭐 먹지?")
            assert (
                "오븐" in menus[-1]
                and "없음" in menus[-1]
                and "기피" in menus[-1]
                and "고수" in menus[-1]
            )
            await send("오늘만 두부 싫어")
            assert requests[-1]["profile"] == {"오븐": "없음", "매운음식": "기피"}
            await send("이제 오븐 샀어")
            await send(first, key=key)
            assert len(updates) == 2 and "오븐 있음" in await send("기억 보여줘")
            await send("오븐 기억 지워줘")
            await send("나에 대해 뭐 알아?")
            assert requests[-1]["profile"] == {"매운음식": "기피"}
            await send("기억 전부 지워줘")
            assert profiles == {"a": {}, "b": {}} and len(updates) == 4

    asyncio.run(run())


def test_profile_guide_grounding(monkeypatch):
    async def llm(message, system, schema):
        return decision(
            schema,
            [],
            tool="search_guides",
            topics=["air"],
            explain=True,
            request="환기 방법",
            answer="",
        ), {}

    async def evidence(ctx, topics, question, usage):
        assert topics == ["air"]
        return [{"excerpt": "환풍기를 사용해요."}]

    async def explain(message, *, guide):
        data = json.loads(message)
        assert (
            guide
            and data["profile"] == {"환풍기": "있음"}
            and data["evidence"] == ["환풍기를 사용해요."]
        )
        yield "text_delta", "[1] 환풍기를 사용해요."

    monkeypatch.setattr(harness, "structured", llm)
    monkeypatch.setattr(guides, "evidence", evidence)
    monkeypatch.setattr(harness, "generate", explain)
    body = harness.Input(request_id=uuid4(), message="우리 집은 어떻게 환기해?")
    card = asyncio.run(
        chat.respond(
            body, None, asyncio.Queue(), {}, {"환풍기": "있음", "두부": "선호"}
        )
    )
    assert card.sources and card.message.startswith("[1]")


@pytest.mark.parametrize("status", [409, 503])
def test_unconfirmed_write(monkeypatch, status):
    async def llm(message, system, schema):
        return decision(schema, [fact("오븐", "없음", "오븐 없어")]), {}

    async def save(*args):
        if status == 503:
            raise httpx.ReadTimeout("offline")
        return False

    monkeypatch.setattr(harness, "structured", llm)
    monkeypatch.setattr(chat.food, "rpc", save)
    body = harness.Input(request_id=uuid4(), message="오븐 없어")
    card = asyncio.run(chat.respond(body, ("id", None), asyncio.Queue(), {}))
    assert "대화 기억 ·" not in card.message and (
        "확인" in card.message or "다시" in card.message
    )


def test_profile_aliases_and_recipe_conflict():
    facts = [
        fact("매운 음식", "기피", "매운 걸 못 먹어"),
        fact("오븐", "없음", "오븐 없고"),
    ]
    assert memory.changes("나는 오븐 없고 매운 걸 못 먹어", facts) == {
        "오븐": "없음",
        "매운음식": "기피",
    }
    profile = {"전자레인지": "없음", "계란": "기피"}
    dish = dict(title="두부구이", steps=["팬에 굽기"], available=["두부 1모"], extra=[])
    assert memory.compatible(dish, profile)
    assert not memory.compatible(dish | {"steps": ["전자렌지에서 1분 가열"]}, profile)
    assert not memory.compatible(dish | {"extra": ["달걀 1개"]}, profile)
    assert memory.compatible(dish | {"extra": ["달걀 1개"]}, {"계란": "선호"})


def test_deleted_context_is_not_reintroduced(monkeypatch):
    async def llm(message, system, schema):
        assert json.loads(message)["history"] == []
        return decision(schema, []), {}

    monkeypatch.setattr(harness, "structured", llm)
    body = harness.Input(
        request_id=uuid4(),
        message="내가 가진 도구는?",
        history=[
            dict(question="오븐 있어", answer="대화 기억 · 오븐 있음", kind="chat"),
            dict(question="오븐 기억 지워줘", answer="지웠어요", kind="chat"),
        ],
    )
    asyncio.run(chat.respond(body, None, asyncio.Queue(), {}))
    assert len(body.history) == 2


def test_pre_migration_compatibility():
    from app import food, household, profile_store

    settings = {"weekly": 30000, "likes": "두부"}
    store = settings.copy()

    def upstream(req):
        name = req.url.path.rsplit("/", 1)[-1]
        if name in ("chat_profile", "replace_chat_profile"):
            return httpx.Response(404, json={"code": "PGRST202"})
        if name == "food_home":
            return httpx.Response(
                200, json={"stock": [], "preferences": store, "spent": 0}
            )
        assert name == "meal_memory"
        store.clear()
        store.update(json.loads(req.content)["p"])
        return httpx.Response(204)

    async def run():
        async with httpx.AsyncClient(
            transport=httpx.MockTransport(upstream), base_url="https://db.invalid"
        ) as client:
            ctx = (uuid4(), client)
            facts = {"오븐": "없음"}
            assert await profile_store.read(client) == {}
            assert await profile_store.replace(ctx, {}, facts, food.rpc)
            assert await household.direct_read(client, "get_chat_profile", {}) == facts
            assert (await food.home(ctx))["preferences"] == settings
            assert (await household.direct_read(client, "get_inventory", {}))[
                "preferences"
            ] == settings
            assert not await profile_store.replace(
                ctx, {}, {"제습기": "있음"}, food.rpc
            )
            await asyncio.gather(
                food.preferences(food.Preferences(weekly=12000), ctx),
                profile_store.replace(ctx, facts, {"오븐": "있음"}, food.rpc),
            )
            assert store == {"weekly": 12000, "_chat_v1": {"오븐": "있음"}}
            await food.preferences(food.Preferences(), ctx)
            assert await profile_store.read(client) == {"오븐": "있음"}
            assert await profile_store.replace(ctx, {"오븐": "있음"}, {}, food.rpc)
            assert not store

    asyncio.run(run())


@pytest.mark.parametrize("code", [401, 403, 404, 500])
def test_no_profile_fallback_on_unrelated_error(code):
    from app import profile_store

    def upstream(req):
        assert req.url.path.endswith("/chat_profile")
        return httpx.Response(code, json={"code": "unavailable"})

    async def run():
        async with httpx.AsyncClient(
            transport=httpx.MockTransport(upstream), base_url="https://db.invalid"
        ) as client:
            with pytest.raises(httpx.HTTPStatusError):
                await profile_store.read(client)

    asyncio.run(run())


def test_settings_memory_requires_account_and_does_not_cache(monkeypatch):
    async def read(ctx, name):
        assert name == "get_chat_profile"
        return {"오븐": "있음" if ctx[0] == "one" else "없음"}

    monkeypatch.setattr(bridge, "call", read)

    async def run():
        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="http://test"
        ) as client:
            assert (await client.get("/web/memory")).status_code == 401
            try:
                for uid, state in [("one", "있음"), ("two", "없음")]:
                    app.dependency_overrides[session.current] = lambda uid=uid: (
                        uid,
                        None,
                    )
                    response = await client.get("/web/memory")
                    assert response.json() == {"오븐": state}
                    assert response.headers["cache-control"] == "no-store"
            finally:
                app.dependency_overrides.pop(session.current, None)

    asyncio.run(run())


def test_equipment_account_and_state_transitions(monkeypatch):
    from app import profile_store

    store = {"one": {"계란": "선호"}, "two": {"세탁기": "없음"}}

    async def read(uid):
        return store[uid].copy()

    async def replace(ctx, previous, updated, rpc):
        assert previous == store[ctx[0]]
        store[ctx[0]] = memory.project(updated)
        return True

    monkeypatch.setattr(profile_store, "read", read)
    monkeypatch.setattr(profile_store, "replace", replace)

    async def run():
        path = "/web/equipment"
        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="http://test"
        ) as client:
            payload = dict(name="세탁기", previous=None, state="있음")
            assert (await client.get(path)).status_code == 401
            assert (await client.post(path, json=payload)).status_code == 401
            try:
                app.dependency_overrides[session.current] = lambda: ("one", "one")
                data = (await client.get(path)).json()
                assert (
                    set(sum(data["groups"].values(), [])) == memory.HOME | memory.TOOLS
                )
                assert (
                    await client.post(path, json={**payload, "name": "계란"})
                ).status_code == 422
                for prev, state in [(None, "있음"), ("있음", "없음"), ("없음", None)]:
                    change = dict(payload, previous=prev, state=state)
                    result = await client.post(path, json=change)
                    assert result.status_code == 200
                    assert result.headers["cache-control"] == "no-store"
                    assert (await client.get(path)).json()["facts"].get(
                        "세탁기"
                    ) == state
                    assert (await client.post(path, json=change)).status_code == 409
                assert store == {"one": {"계란": "선호"}, "two": {"세탁기": "없음"}}
                batch = path + "/batch"
                store["one"]["인덕션"] = "있음"
                changes = [
                    payload,
                    dict(name="쿡탑", previous=None, state="없음"),
                    dict(name="인덕션", previous=None, state=None),
                ]
                body = {"changes": changes}
                assert (await client.post(batch, json=body)).status_code == 409
                assert store["one"] == {"계란": "선호", "인덕션": "있음"}
                changes[-1]["previous"] = "있음"
                assert (await client.post(batch, json=body)).status_code == 200
                assert store["one"] == {
                    "계란": "선호",
                    "쿡탑": "없음",
                    "세탁기": "있음",
                }
                assert store["two"] == {"세탁기": "없음"}
                changes.append(payload)
                assert (await client.post(batch, json=body)).status_code == 422
                store["one"] = dict.fromkeys(
                    sorted((memory.HOME | memory.TOOLS) - {"세탁기"})[: memory.LIMIT],
                    "있음",
                )
                assert (await client.post(path, json=payload)).status_code == 422
            finally:
                app.dependency_overrides.pop(session.current, None)

    asyncio.run(run())
