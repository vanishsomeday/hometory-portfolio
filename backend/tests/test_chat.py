import asyncio
import json
from uuid import uuid4

import httpx
import pytest
from pydantic import ValidationError

from app import dialogue, harness, session
from app.main import app


def request(method, path, token=None, **body):
    async def run():
        headers = {"Authorization": "Bearer " + token} if token else {}
        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="http://test"
        ) as client:
            return await client.request(method, path, headers=headers, json=body)

    return asyncio.run(run())


def test_private_routes():
    assert request("GET", "/me").status_code == 401
    assert request("GET", "/jobs/" + str(uuid4())).status_code == 401
    assert (
        request("POST", "/chat", message="안녕", request_id=str(uuid4())).status_code
        == 401
    )
    assert (
        "private-value"
        not in request("POST", "/auth/login", password="private-value").text
    )


def test_actions_and_negation():
    for data in [
        {"action": "delete"},
        {"message": "hi", "action": "cook"},
        {"message": " "},
        {"message": "hi", "user_id": "x"},
    ]:
        with pytest.raises(ValidationError):
            harness.Input(request_id=uuid4(), **data)
    assert harness.local(harness.Input(request_id=uuid4(), message="안 배고파")) is None


def test_sessions_and_stream(monkeypatch):
    uid = str(uuid4())

    def handle(req):
        if req.url.path.endswith("/food_home"):
            return httpx.Response(
                200, json={"preferences": {}, "stock": [], "spent": 0}
            )
        if req.url.path.endswith("/token"):
            return httpx.Response(
                200,
                json={
                    "access_token": "test",
                    "refresh_token": "refresh",
                    "expires_in": 3600,
                    "user": {"app_metadata": {"team5": True}, "id": uid},
                },
            )
        if req.url.path.endswith("/logout"):
            return httpx.Response(204)
        if req.headers["Authorization"] == "Bearer expired":
            return httpx.Response(401)
        return httpx.Response(
            200,
            json={
                "id": uid,
                "app_metadata": {
                    "team5": req.headers["Authorization"] == "Bearer test"
                },
            },
        )

    monkeypatch.setattr(
        session,
        "database",
        lambda token=None: httpx.AsyncClient(
            transport=httpx.MockTransport(handle),
            base_url="https://auth.invalid",
            headers={"Authorization": "Bearer " + str(token)},
        ),
    )
    assert (
        request(
            "POST", "/auth/login", email="dev@example.invalid", password="abc"
        ).json()["access_token"]
        == "test"
    )
    assert request("POST", "/auth/refresh", refresh_token="refresh").status_code == 200
    assert request("GET", "/me", "expired").status_code == 401
    assert request("GET", "/me", "stranger").status_code == 403
    r = request("POST", "/chat", "test", message="식사 선택", request_id=str(uuid4()))
    assert r.headers["content-type"].startswith("text/event-stream")
    assert "event: completed" in r.text
    assert (
        json.loads(r.text.split("event: component\ndata: ")[1].splitlines()[0])[
            "actions"
        ][0]["id"]
        == "cook"
    )
    assert request("POST", "/auth/logout", "test").status_code == 204


def test_single_model_call_and_replay(monkeypatch):
    uid = str(uuid4())
    calls = []
    rows = []

    def handle(req):
        if req.url.path.endswith("/user"):
            return httpx.Response(
                200, json={"id": uid, "app_metadata": {"team5": True}}
            )
        if req.url.path.endswith("ai_usage_logs"):
            return httpx.Response(201)
        if req.method == "POST":
            rows.append(dict(json.loads(req.content), id=str(uuid4())))
        if req.method == "PATCH":
            rows[0].update(json.loads(req.content))
        return httpx.Response(200, json=rows)

    from app.bridge import bridge

    async def profile(ctx, name):
        assert name == "get_chat_profile"
        return {}

    monkeypatch.setattr(bridge, "call", profile)

    async def generate(body, profile):
        calls.append(body.message)
        return dialogue.Reply(
            tool="none", response=harness.Advice(answer="안녕하세요", choices=None)
        ), {"prompt_tokens": 2, "completion_tokens": 3}

    monkeypatch.setattr(
        session,
        "database",
        lambda token=None: httpx.AsyncClient(
            transport=httpx.MockTransport(handle),
            base_url="https://auth.invalid",
            headers={"Authorization": "Bearer test"},
        ),
    )
    monkeypatch.setattr(dialogue, "decide", generate)
    monkeypatch.setenv("OPENAI_API_KEY", "mock")
    key = str(uuid4())
    for _ in range(2):
        r = request("POST", "/chat", "test", request_id=key, message="안녕")
        assert "안녕하세요" in r.text
    assert (
        request("POST", "/chat", "test", request_id=key, message="달라").status_code
        == 409
    )
    assert request("GET", "/jobs/" + key, "test").json()["status"] == "completed"
    assert calls == ["안녕"]


def test_recover_stale_request():
    from datetime import UTC, datetime, timedelta

    from app.jobs import lookup_job

    async def run():
        for kind in ("chat", "receipt"):
            for race in (False, True):
                row = dict(
                    status="running",
                    created_at=(datetime.now(UTC) - timedelta(seconds=125)).isoformat(),
                )

                def handler(req, kind=kind, race=race, row=row):
                    assert (
                        req.url.params["kind"] == "eq." + kind
                        and req.url.params["user_id"] == "eq.user"
                    )
                    if req.method == "PATCH":
                        assert req.url.params["status"] == "eq.running"
                        if race:
                            row.update(status="completed")
                            return httpx.Response(200, json=[])
                        row.update(json.loads(req.content))
                    return httpx.Response(200, json=[row])

                async with httpx.AsyncClient(
                    transport=httpx.MockTransport(handler),
                    base_url="https://test.invalid",
                ) as c:
                    result = await lookup_job(("user", c), uuid4(), kind)
                    assert (
                        row["status"]
                        == result["status"]
                        == ("completed" if race else "failed")
                    )

    asyncio.run(run())


@pytest.mark.parametrize("stock", [[], [{"name": "두부", "quantity": 1, "unit": "모"}]])
@pytest.mark.parametrize("configured", [True, False])
def test_seasonal_selection(monkeypatch, stock, configured):
    from app import chat

    if configured:
        monkeypatch.setenv("FOODSAFETY_KEY", "fixture")
    else:
        monkeypatch.delenv("FOODSAFETY_KEY", raising=False)
    calls = []

    async def lookup(ctx, name, params=None):
        calls.append((name, params))
        if name == "get_inventory":
            return {"preferences": {}, "stock": stock, "spent": 0}
        return {"items": [{"name": "고구마찜"}]}

    async def cook(message):
        assert "제철 재료 고구마" in message
        assert ("고구마찜" in message) == configured
        return harness.card("chat", "ok"), {}

    monkeypatch.setattr(chat.bridge, "call", lookup)
    monkeypatch.setattr(harness, "cook_recipe", cook)
    body = harness.Input(
        request_id=uuid4(), action="cook", seasonal_ingredient="고구마"
    )
    asyncio.run(chat.respond(body, None, asyncio.Queue(), {}))
    expected = [("get_inventory", None)]
    if configured:
        expected.append(("find_recipes", {"ingredient": "고구마"}))
    assert calls == expected


def test_seasonal_selection_requires_known_food_and_cook():
    for action, ingredient in [("delivery", "고구마"), ("cook", "임의요청")]:
        with pytest.raises(ValidationError):
            harness.Input(
                request_id=uuid4(), action=action, seasonal_ingredient=ingredient
            )
