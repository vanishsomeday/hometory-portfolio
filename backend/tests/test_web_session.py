import asyncio

import httpx
import pytest
from fastapi import HTTPException

from app import session, web_session
from app.main import app


def test_browser_login_refresh_and_logout(monkeypatch):
    calls = []

    async def exchange(grant, data):
        calls.append(grant)
        if grant == "refresh_token":
            assert data == {"refresh_token": "rotate-1"}
        return session.Session(
            access_token="short", refresh_token=f"rotate-{len(calls)}", expires_in=600
        )

    monkeypatch.setattr(session, "exchange", exchange)

    async def run():
        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="https://test"
        ) as c:
            login = {"email": "user@example.invalid", "password": "test"}
            assert (await c.post("/web/session/login", json=login)).status_code == 403
            c.headers["X-Chagok-Web"] = "1"
            assert (await c.post("/web/session/restore")).status_code == 204
            assert (
                await c.post(
                    "/web/session/restore", headers={"Sec-Fetch-Site": "cross-site"}
                )
            ).status_code == 403
            r = await c.post("/web/session/login", json=login)
            assert r.status_code == 200 and "rotate-" not in r.text
            assert all(
                x in r.headers["set-cookie"].lower()
                for x in ["secure", "httponly", "samesite=strict", "path=/web/session"]
            )
            assert "cookie" not in c.build_request("GET", "/static/site.js").headers
            r = await c.post("/web/session/restore")
            assert (
                r.json()["access_token"] == "short"
                and c.cookies[web_session.COOKIE] == "rotate-2"
            )
            assert (await c.post("/web/session/logout")).status_code == 204
            assert (await c.post("/web/session/restore")).status_code == 204
            assert web_session.COOKIE not in c.cookies
            native = await c.post("/auth/login", json=login)
            assert (
                native.json()["refresh_token"] == "rotate-3"
                and "set-cookie" not in native.headers
            )

    asyncio.run(run())


@pytest.mark.parametrize("status", [401, 503])
def test_browser_expired_or_unavailable(monkeypatch, status):
    async def fail(*args):
        raise HTTPException(status)

    monkeypatch.setattr(session, "exchange", fail)

    async def run():
        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="https://test"
        ) as c:
            r = await c.post(
                "/web/session/restore",
                headers={"X-Chagok-Web": "1", "Cookie": web_session.COOKIE + "=test"},
            )
            assert r.status_code == status
            assert ("set-cookie" in r.headers) == (status == 401)

    asyncio.run(run())


def test_demo_link(monkeypatch):
    async def login(body):
        return session.Session(
            access_token="demo", refresh_token="private", expires_in=3600
        )

    monkeypatch.setattr(session, "login", login)
    monkeypatch.setattr(web_session, "pending", {})
    monkeypatch.setattr(web_session, "active", {})
    monkeypatch.setattr(web_session, "monotonic", lambda: 0)

    async def run():
        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="https://test"
        ) as c:
            data = {"email": "demo@example.invalid", "password": "test"}
            path = "/web/session/demo"
            assert (await c.post(path + "-link", json=data)).status_code == 403
            c.headers["X-Chagok-Web"] = "1"
            r = await c.post(path + "-link", json=data)
            assert set(r.json()) == {"code", "expires_in"} and not c.cookies
            code = {"code": r.json()["code"]}
            c.cookies.set(web_session.COOKIE, "existing")
            assert (await c.post(path, json=code)).status_code == 409
            c.cookies.clear()
            r = await c.post(path, json=code)
            assert r.json()["access_token"] == "demo"
            assert (
                "private" not in r.text
                and "max-age" not in r.headers["set-cookie"].lower()
            )
            assert web_session.COOKIE not in c.cookies
            assert (await c.post("/web/session/restore")).json() == r.json()
            await c.post("/web/session/logout")
            assert not c.cookies and not web_session.active
            assert (await c.post(path, json=code)).status_code == 401
            r = await c.post(path + "-link", json=data)
            monkeypatch.setattr(web_session, "monotonic", lambda: 901)
            assert (
                await c.post(path, json={"code": r.json()["code"]})
            ).status_code == 401

    asyncio.run(run())
