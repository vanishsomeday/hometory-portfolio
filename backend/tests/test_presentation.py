import asyncio
from types import SimpleNamespace
from uuid import uuid4

import httpx
import pytest
from fastapi import HTTPException

from app import presentation, session
from app.main import app


def test_presentation_window(monkeypatch, tmp_path):
    now = presentation.END - 6000
    monkeypatch.setattr(presentation, "time", SimpleNamespace(time=lambda: now))
    seed = tmp_path / "seed"
    monkeypatch.setattr(presentation, "SEED", seed)
    demo = presentation.Presentation()
    monkeypatch.setattr(presentation, "demo", demo)
    monkeypatch.setattr(session, "demo", demo)
    uid = str(uuid4())
    grants = []

    async def upstream(req):
        if req.url.path == "/auth/v1/token":
            grants.append(req.content)
            return httpx.Response(
                200,
                json={
                    "user": {
                        "id": uid,
                        "app_metadata": {"team5": True},
                        "email": presentation.ACCOUNT,
                    },
                    "access_token": "server-only",
                    "refresh_token": "rotated",
                    "expires_in": 3600,
                },
            )
        assert req.url.path == "/auth/v1/user"
        assert req.headers["Authorization"] == "Bearer server-only"
        return httpx.Response(200, json={"id": uid, "app_metadata": {"team5": True}})

    def database(token=None):
        return httpx.AsyncClient(
            base_url="https://auth.invalid",
            transport=httpx.MockTransport(upstream),
            headers={"Authorization": f"Bearer {token}"},
        )

    monkeypatch.setattr(session, "database", database)

    async def run():
        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app),
            base_url="https://test",
            headers={"X-Chagok-Web": "1"},
        ) as c:
            url = "/web/session/restore"
            start = {"X-Presentation": "start"}
            assert (await c.post(url, headers=start)).status_code == 204
            seed.write_text("seed-credential")
            assert (await c.post(url)).status_code == 204
            assert (
                await c.post(url, headers={**start, "Sec-Fetch-Site": "cross-site"})
            ).status_code == 403
            a, b = await asyncio.gather(
                c.post(url, headers=start), c.post(url, headers=start)
            )
            assert len(grants) == 1 and not seed.exists()
            assert not c.cookies and a.json()["presentation"]
            assert "server-only" not in a.text and "rotated" not in a.text
            first, second = [
                {"Authorization": "Bearer " + r.json()["access_token"]} for r in (a, b)
            ]
            assert first != second
            assert (await c.get("/me", headers=first)).json()["user_id"] == uid
            assert (await c.post("/auth/logout", headers=first)).status_code == 204
            assert (await c.get("/me", headers=first)).status_code == 401
            nonlocal now
            now += 3599
            assert (await c.get("/me", headers=second)).status_code == 200
            assert len(grants) == 2 and b"rotated" in grants[1]
            existing = await c.post(
                url, headers={**start, "Cookie": "__Secure-chagok-session=existing"}
            )
            assert "presentation" not in existing.json()
            c.cookies.clear()
            now = presentation.END
            assert (await c.get("/me", headers=second)).status_code == 401
            assert (await c.post(url, headers=start)).status_code == 204
            assert not demo.visitors and demo.refresh is None

    asyncio.run(run())


def test_other_account_cannot_activate(monkeypatch):
    def database():
        return httpx.AsyncClient(
            base_url="https://auth.invalid",
            transport=httpx.MockTransport(
                lambda req: httpx.Response(
                    200,
                    json={
                        "user": {
                            "id": str(uuid4()),
                            "app_metadata": {"team5": True},
                            "email": "other@example.invalid",
                        }
                    },
                )
            ),
        )

    monkeypatch.setattr(session, "database", database)
    with pytest.raises(HTTPException) as info:
        asyncio.run(
            session.exchange("refresh_token", {}, required_email=presentation.ACCOUNT)
        )
    assert info.value.status_code == 403
