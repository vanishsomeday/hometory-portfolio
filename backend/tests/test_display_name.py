import asyncio
import json
from uuid import uuid4

import httpx

from app import session
from app.main import app


def test_account_display_name(monkeypatch):
    users = {
        k: {
            "id": str(uuid4()),
            "app_metadata": {"team5": True},
            "user_metadata": {"other": "keep"},
        }
        for k in ("a", "b")
    }

    def upstream(req):
        assert req.url.path == "/auth/v1/user"
        user = users[req.headers["Authorization"].split()[1]]
        if req.method == "PUT":
            payload = json.loads(req.content)
            assert set(payload) == {"data"}
            assert set(payload["data"]) == {"hometory_name"}
            user["user_metadata"].update(payload["data"])
        return httpx.Response(200, json=user)

    monkeypatch.setattr(
        session,
        "database",
        lambda token: httpx.AsyncClient(
            transport=httpx.MockTransport(upstream),
            base_url="https://auth.invalid",
            headers={"Authorization": f"Bearer {token}"},
        ),
    )

    async def run():
        url = "/web/display-name"
        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="https://test"
        ) as c:
            assert (await c.post(url, json={"name": "토리"})).status_code == 401
            c.headers["Authorization"] = "Bearer a"
            assert (await c.get("/me")).json()["display_name"] is None
            for bad in [
                {"name": "x" * 17},
                {"name": "a\nb"},
                {"name": "토리", "user_id": users["b"]["id"]},
            ]:
                assert (await c.post(url, json=bad)).status_code == 422
            assert (await c.post(url, json={"name": "  다람이  "})).json() == {
                "display_name": "다람이"
            }
            assert (await c.get("/me")).json()["display_name"] == "다람이"
            assert (await c.get("/me", headers={"Authorization": "Bearer b"})).json()[
                "display_name"
            ] is None
            assert (await c.post(url, json={"name": "  "})).json() == {
                "display_name": ""
            }
            assert users["a"]["user_metadata"]["other"] == "keep"

    asyncio.run(run())
