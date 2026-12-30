"""Browser-only session transport. iOS keeps using /auth and its Keychain."""

import asyncio
import secrets
from time import monotonic

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from pydantic import BaseModel, SecretStr

from . import presentation, session

COOKIE = "__Secure-chagok-session"
PATH = "/web/session"


def browser(request: Request):
    # Cross-origin forms cannot supply this header. CORS is not enabled.
    if (
        request.headers.get("X-Chagok-Web") != "1"
        or request.headers.get("Sec-Fetch-Site", "same-origin") != "same-origin"
    ):
        raise HTTPException(403, "same_origin_required")


router = APIRouter(prefix=PATH, dependencies=[Depends(browser)])


def issue(response: Response, credentials: session.Session):
    response.set_cookie(
        COOKIE,
        credentials.refresh_token,
        max_age=30 * 86400,
        path=PATH,
        secure=True,
        httponly=True,
        samesite="strict",
    )
    return {
        "access_token": credentials.access_token,
        "expires_in": credentials.expires_in,
    }


def clear(response: Response):
    response.delete_cookie(
        COOKIE, path=PATH, secure=True, httponly=True, samesite="strict"
    )


# The demo runs in a single uvicorn process. Restarts invalidate all links.
DEMO_COOKIE = "__Secure-chagok-demo"
pending: dict[str, tuple[str, float, float]] = {}
active: dict[str, tuple[str, float]] = {}


class DemoLink(BaseModel):
    code: SecretStr


def clear_demo(request: Request, response: Response):
    key = request.cookies.get(DEMO_COOKIE)
    if key:
        active.pop(key, None)
        response.delete_cookie(
            DEMO_COOKIE, path=PATH, secure=True, httponly=True, samesite="strict"
        )


@router.post("/demo-link")
async def demo_link(body: session.Login):
    if len(pending) + len(active) >= 100:
        raise HTTPException(429, "demo_busy")
    credentials = await session.login(body)
    code = secrets.token_urlsafe(32)
    lifetime = min(900, credentials.expires_in)
    now = monotonic()
    pending[code] = (
        credentials.access_token,
        now + credentials.expires_in,
        now + lifetime,
    )
    asyncio.get_running_loop().call_later(lifetime, pending.pop, code, None)
    return {"code": code, "expires_in": lifetime}


@router.post("/demo")
async def redeem(body: DemoLink, request: Request, response: Response):
    if request.cookies.get(COOKIE) or request.cookies.get(DEMO_COOKIE) in active:
        raise HTTPException(409, "already_signed_in")
    entry = pending.pop(body.code.get_secret_value(), None)
    now = monotonic()
    if not entry or entry[2] <= now:
        raise HTTPException(401, "invalid_demo_link")
    token, deadline, _ = entry
    key = secrets.token_urlsafe(32)
    active[key] = (token, deadline)
    asyncio.get_running_loop().call_later(deadline - now, active.pop, key, None)
    response.set_cookie(
        DEMO_COOKIE, key, path=PATH, secure=True, httponly=True, samesite="strict"
    )
    return {"access_token": token, "expires_in": int(deadline - now)}


@router.post("/login")
async def login(body: session.Login, request: Request, response: Response):
    credentials = await session.login(body)
    clear_demo(request, response)
    return issue(response, credentials)


@router.post("/restore")
async def restore(request: Request, response: Response):
    demo = active.get(request.cookies.get(DEMO_COOKIE, ""))
    if demo and demo[1] > monotonic():
        return {"access_token": demo[0], "expires_in": int(demo[1] - monotonic())}
    clear_demo(request, response)
    token = request.cookies.get(COOKIE)
    if not token:
        if request.headers.get("X-Presentation") == "start":
            guest = await presentation.demo.start()
            if guest:
                return guest
        return Response(status_code=204)
    try:
        credentials = await session.exchange("refresh_token", {"refresh_token": token})
    except HTTPException as error:
        if error.status_code not in (401, 403):
            raise
        expired = Response(status_code=401)
        clear(expired)
        return expired
    return issue(response, credentials)


@router.post("/logout")
async def logout(request: Request):
    response = Response(status_code=204)
    clear_demo(request, response)
    clear(response)
    return response
