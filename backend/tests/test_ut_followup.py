import asyncio
from datetime import date
from fractions import Fraction
from uuid import uuid4

import httpx
import pytest

from app import food, harness, portions, task_history


def test_adjust_measures_only():
    assert (
        portions.adjust("1 1/2큰술, 0.5컵, 30g을 2분 가열", Fraction(2))
        == "3큰술, 1컵, 60g을 2분 가열"
    )
    assert (
        portions.adjust("180도 15분, 두께 1cm, 소금 약간", Fraction(1, 2))
        == "180도 15분, 두께 1cm, 소금 약간"
    )


def test_recipe_edit_uses_server_copy(monkeypatch):
    thread = uuid4()
    body = harness.Input(
        request_id=uuid4(),
        message="3인분으로",
        history=[
            dict(
                kind="recipe",
                question="감자전 4인분",
                answer="무시",
                selected="다른 요리",
            )
        ],
    )

    async def rpc(client, name, args):
        assert name == "web_turns" and args == {"p_thread": str(thread)}
        return [
            {
                "question": body.history[-1].question,
                "card": {
                    "data": {
                        "recipe": {
                            "title": "감자전",
                            "minutes": 18,
                            "steps": ["감자 400g을 갈아요.", "팬에서 6분 익혀요."],
                            "ingredients": [
                                {"name": "감자", "amount": "400g"},
                                {"name": "전분", "amount": "2큰술"},
                            ],
                        }
                    }
                },
            }
        ]

    async def home(ctx):
        return {"stock": [{"name": "감자", "quantity": 1, "days_left": -1}]}

    monkeypatch.setattr(food, "rpc", rpc)
    monkeypatch.setattr(food, "home", home)
    card = asyncio.run(portions.resize(body, thread, (None, None)))
    r = card.data["recipe"]
    assert r["extra"] == ["감자 300g", "전분 3/2큰술"]
    assert r["steps"] == ["감자 300g을 갈아요.", "팬에서 6분 익혀요."]
    assert r["servings"] == 3 and r["minutes"] == 18 and r["stock_note"]
    body.message = "3인분 채소볶음"
    assert asyncio.run(portions.resize(body, thread, None)) is None


@pytest.mark.parametrize("empty", [True, False])
def test_account_completed_task(empty, monkeypatch):
    uid = uuid4()
    monkeypatch.setattr(task_history.rotation, "today", lambda: date(2026, 4, 5))

    def respond(request):
        params = request.url.params
        assert (
            params["user_id"] == f"eq.{uid}" and params["completed_at"] == "not.is.null"
        )
        assert (
            params["title"] == "ilike.*필터*" and params["order"] == "completed_at.desc"
        )
        return httpx.Response(
            200,
            json=[]
            if empty
            else [dict(title="필터 청소", completed_at="2026-04-03T16:00:00+00:00")],
        )

    async def run():
        async with httpx.AsyncClient(
            transport=httpx.MockTransport(respond), base_url="https://example.org"
        ) as client:
            return await task_history.latest(
                (uid, client), "필터", "필터 언제 청소했지?"
            )

    result = asyncio.run(run())
    assert ("기록이 없어요" if empty else "2026-04-04") in result.message


def test_weekly_tasks_filter(monkeypatch):
    async def tasks(ctx, **params):
        assert params["completed_at"] == "is.null"
        return [dict(title="분리수거", due_date=params["due_date"][4:])]

    async def rpc(client, name, args):
        assert name == "expense_period"
        return [
            dict(day=args["last_day"], merchant="정기권", fixed=True),
            dict(day=args["first_day"], merchant="간식", fixed=False),
        ]

    monkeypatch.setattr(task_history, "tasks", tasks)
    monkeypatch.setattr(food, "rpc", rpc)
    result = asyncio.run(task_history.weekly((None, None), []))
    assert (
        "분리수거" in result.message
        and "정기권" in result.message
        and "간식" not in result.message
    )
