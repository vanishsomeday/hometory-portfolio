import os
from uuid import UUID

import httpx
from fastapi import APIRouter, Depends, HTTPException, Request, Response
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from pydantic import BaseModel, Field, SecretStr

from .presentation import PREFIX, demo

router = APIRouter()
bearer = HTTPBearer(auto_error=False)


class Login(BaseModel):
    email: str = Field(min_length=3, max_length=254)
    password: SecretStr = Field(min_length=1, max_length=1024)


class Refresh(BaseModel):
    refresh_token: SecretStr = Field(min_length=1, max_length=4096)


class Session(BaseModel):
    access_token: str
    refresh_token: str
    expires_in: int


def database(token: str | None = None):
    key = os.getenv("SUPABASE_PUBLISHABLE_KEY")
    url = os.getenv("SUPABASE_URL")
    if not key or not url:
        raise HTTPException(503, "auth_unavailable")
    headers = {"apikey": key}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    return httpx.AsyncClient(base_url=url, headers=headers, timeout=15)


def verified_id(user: dict) -> UUID:
    if user.get("app_metadata", {}).get("team5") is not True:
        raise HTTPException(403, "team_account_required")
    return UUID(user["id"])


async def exchange(grant: str, data: dict, *, required_email: str | None = None):
    async with database() as client:
        r = await client.post("/auth/v1/token", params={"grant_type": grant}, json=data)
    if not r.is_success:
        raise HTTPException(
            429 if r.status_code == 429 else 503 if r.status_code >= 500 else 401,
            "session_unavailable",
        )
    payload = r.json()
    verified_id(payload["user"])
    if required_email and payload["user"].get("email") != required_email:
        raise HTTPException(403, "presentation_account_required")
    return Session.model_validate(payload)


@router.post("/auth/login", response_model=Session)
async def login(body: Login):
    return await exchange(
        "password",
        {"email": body.email.strip(), "password": body.password.get_secret_value()},
    )


@router.post("/auth/refresh", response_model=Session)
async def refresh(body: Refresh):
    return await exchange(
        "refresh_token", {"refresh_token": body.refresh_token.get_secret_value()}
    )


async def current(
    request: Request, credentials: HTTPAuthorizationCredentials | None = Depends(bearer)
):
    if not credentials:
        raise HTTPException(401, "sign_in_required")
    token = credentials.credentials
    if token.startswith(PREFIX):
        token = await demo.resolve(token)
    async with database(token) as client:
        r = await client.get("/auth/v1/user")
        if not r.is_success:
            raise HTTPException(
                401 if r.status_code in (401, 403) else 503, "session_unavailable"
            )
        user = r.json()
        uid = verified_id(user)
        request.state.display_name = display_name(user)
        yield uid, client


def display_name(user):
    value = (user.get("user_metadata") or {}).get("hometory_name")
    return value.strip()[:16] if isinstance(value, str) else None


class DisplayName(BaseModel, extra="forbid"):
    name: str = Field(max_length=16, pattern=r"^[^\x00-\x1f\x7f]*$")


@router.get("/me")
async def me(request: Request, ctx=Depends(current)):
    return {"user_id": ctx[0], "display_name": request.state.display_name}


@router.post("/web/display-name")
async def save_display_name(body: DisplayName, ctx=Depends(current)):
    # Use only the signed-in user's token and a fixed, presentation-only field.
    name = body.name.strip()
    response = await ctx[1].put("/auth/v1/user", json={"data": {"hometory_name": name}})
    if not response.is_success:
        raise HTTPException(503, "name_update_failed")
    user = response.json()
    if verified_id(user) != ctx[0] or display_name(user) != name:
        raise HTTPException(503, "name_update_failed")
    return {"display_name": name}


@router.post("/auth/logout", status_code=204)
async def logout(
    ctx=Depends(current),
    credentials: HTTPAuthorizationCredentials = Depends(bearer),
):
    if credentials.credentials.startswith(PREFIX):
        demo.visitors.discard(credentials.credentials)
        return Response(status_code=204)
    r = await ctx[1].post("/auth/v1/logout", params={"scope": "local"})
    if not r.is_success:
        raise HTTPException(503, "logout_failed")
    return Response(status_code=204)
